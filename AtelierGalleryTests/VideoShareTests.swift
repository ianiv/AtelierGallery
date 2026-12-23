import Foundation
import Synchronization
import Testing

@testable import AtelierGallery

@Suite(.timeLimit(.minutes(1)))
struct VideoShareTests {
  private let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
  private let project = ProjectID("UG9ydHJhaXRz")
  private let video = FakeProject.image(5, isVideo: true)

  private var key: OriginalKey { OriginalKey(project: project, image: video.id) }

  private func makeModel(
    videos server: FakeVideos,
    originals: FakeOriginals = FakeOriginals(),
    presenter: FakeSharePresenter = FakeSharePresenter(),
    stripped: StripLog,
    leases: ((VideoLeases) -> Void)? = nil
  ) -> ShareModel {
    let originals = OriginalStore(cache: OriginalCache(directory: directory.appending(component: "o"))) { key, folder, progress in
      try await originals.download(key, into: folder, progress: progress)
    }
    let timing = VideoStore.Timing(sleep: { _ in await Task.yield() }, stopwatch: { { .zero } })
    let cache = VideoCache(directory: directory.appending(component: "v"))
    let videos = VideoStore(cache: cache, timing: timing) { key, folder, progress in
      try await server.fetch(key, into: folder, progress: progress)
    }
    leases?(videos.leases)
    return ShareModel(
      store: originals,
      videos: videos,
      presenter: presenter,
      runInBackground: FakeBackgroundRunner().run,
      stripVideo: { file, _ in
        stripped.record(file.filename)
        return file
      }
    )
  }

  private func wait(until condition: () -> Bool) async {
    while !condition() { await Task.yield() }
  }

  private func handOffItem(_ model: ShareModel) -> ShareItem? {
    if case .handingOff(let item) = model.phase { item } else { nil }
  }

  @Test func sharesTheVideoFileAfterPreparing() async throws {
    let server = FakeVideos(outcomes: [.preparing(0.5, .seconds(1))])
    let originals = FakeOriginals()
    let stripped = StripLog()
    let model = makeModel(videos: server, originals: originals, stripped: stripped)
    model.start(video, in: project, removingMetadata: true, asVideo: true)
    #expect(model.request?.sharesVideo == true)
    await wait { handOffItem(model) != nil }
    let item = try #require(handOffItem(model))
    #expect(item.file.filename == "\(video.id.rawValue).mp4")
    #expect(item.title == item.file.filename, "A shared video isn't a poster frame")
    #expect(stripped.names == [item.file.filename])
    #expect(server.stats.started == 2)
    #expect(originals.stats.started == 0)
  }

  @Test func keepingMetadataSharesTheVideoAsIs() async throws {
    let stripped = StripLog()
    let model = makeModel(videos: FakeVideos(), stripped: stripped)
    model.start(video, in: project, removingMetadata: false, asVideo: true)
    await wait { handOffItem(model) != nil }
    #expect(stripped.names.isEmpty)
  }

  @Test func showsTheVideosOwnProgressInTheModal() async throws {
    let server = FakeVideos(open: false)
    let model = makeModel(videos: server, stripped: StripLog())
    model.start(video, in: project, removingMetadata: false, asVideo: true)
    await wait { model.phase == .working(key, .fetching) }
    let request = try #require(model.request)
    let download = try #require(model.videoDownload(for: request))
    await wait { download.state == .downloading }
    #expect(model.isShowingModal)
    model.cancel()
    #expect(model.phase == .idle)
    await wait { download.state == .idle }
  }

  @Test func aFailedEncodeOffersTryAgain() async throws {
    let failure = GalleryError.server(status: 500, message: "The encode failed.")
    let server = FakeVideos(outcomes: [.failure(failure)])
    let model = makeModel(videos: server, stripped: StripLog())
    model.start(video, in: project, removingMetadata: true, asVideo: true)
    await wait { model.phase == .working(key, .failed(failure)) }
    model.retry()
    await wait { handOffItem(model) != nil }
    #expect(server.stats.started == 2)
  }

  @Test func withoutVideosTheVideoSharesItsPosterFrame() async throws {
    let model = ShareModel(
      store: OriginalStore(cache: OriginalCache(directory: directory)) { key, folder, progress in
        try await FakeOriginals().download(key, into: folder, progress: progress)
      },
      presenter: FakeSharePresenter(),
      runInBackground: FakeBackgroundRunner().run
    )
    model.start(video, in: project, removingMetadata: false, asVideo: true)
    #expect(model.request?.sharesVideo == false)
    await wait { handOffItem(model) != nil }
    #expect(handOffItem(model)?.title.hasPrefix("Poster Frame · ") == true)
  }

  @Test func theSharedVideoIsKeptUntilTheShareEnds() async throws {
    var leases: VideoLeases?
    let presenter = FakeSharePresenter()
    let model = makeModel(videos: FakeVideos(), presenter: presenter, stripped: StripLog()) { leases = $0 }
    model.start(video, in: project, removingMetadata: false, asVideo: true)
    #expect(leases?.heldKeys == [key])
    await wait { handOffItem(model) != nil }
    model.modalDidDismiss()
    #expect(leases?.heldKeys == [key], "While the share sheet is up")
    presenter.finish()
    #expect(leases?.heldKeys.isEmpty == true)

    model.start(video, in: project, removingMetadata: false, asVideo: true)
    model.cancel()
    #expect(leases?.heldKeys.isEmpty == true)
  }

  @Test func titlesFollowWhatIsShared() {
    let still = FakeProject.image(1)
    #expect(ShareControl.title(for: still, sharesVideo: true) == "Share")
    #expect(ShareControl.title(for: video, sharesVideo: true) == "Share Video")
    #expect(ShareControl.title(for: video, sharesVideo: false) == "Share Poster Frame")
    #expect(
      ShareControl.alternateTitle(for: video, sharesVideo: true, removesMetadata: true) == "Share Video with Metadata"
    )
    #expect(
      ShareControl.alternateTitle(for: video, sharesVideo: true, removesMetadata: false) == "Share Video without Metadata"
    )
    #expect(ShareControl.alternateTitle(for: still, sharesVideo: false, removesMetadata: true) == "Share with Metadata")
  }
}

nonisolated final class StripLog: Sendable {
  private let storage = Mutex<[String]>([])

  func record(_ name: String) { storage.withLock { $0.append(name) } }
  var names: [String] { storage.withLock { $0 } }
}
