import Foundation
import Synchronization
import Testing
import UIKit

@testable import AtelierGallery

/// Records what would have been shown in the share sheet. `finish()` plays the user closing it.
final class FakeSharePresenter: SharePresenting {
  weak var anchor: UIView?
  private(set) var presented: [ShareItem] = []
  private var completions: [() -> Void] = []

  func present(_ item: ShareItem, completion: @escaping () -> Void) {
    presented.append(item)
    completions.append(completion)
  }

  func finish() {
    completions.removeFirst()()
  }

  private(set) var batches: [(items: [ShareItem], title: String)] = []
  private var batchCompletions: [(Bool) -> Void] = []

  func present(_ items: [ShareItem], title: String, completion: @escaping (_ completed: Bool) -> Void) {
    batches.append((items, title))
    batchCompletions.append(completion)
  }

  /// Plays the user closing the batch share sheet, having gone through with an activity or not.
  func finishBatch(completed: Bool) {
    batchCompletions.removeFirst()(completed)
  }
}

/// Runs the operation like `BackgroundExecution`, but lets a test expire it as the system would.
final class FakeBackgroundRunner {
  private(set) var runs = 0
  private var current: Task<OriginalFile, any Error>?

  var run: ShareModel.BackgroundRunner {
    { [self] _, operation in
      runs += 1
      let work = Task { try await operation() }
      current = work
      return try await withTaskCancellationHandler {
        try await work.value
      } onCancel: {
        work.cancel()
      }
    }
  }

  func expire() {
    current?.cancel()
  }
}

@Suite(.timeLimit(.minutes(1)))
struct ShareModelTests {
  private let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
  private let project = ProjectID("UG9ydHJhaXRz")
  private let image = FakeProject.image(42)

  private func makeStore(_ server: FakeOriginals, sleep: @escaping OriginalStore.Sleep = { _ in }) -> OriginalStore {
    OriginalStore(cache: OriginalCache(directory: directory), sleep: sleep) { key, folder, progress in
      try await server.download(key, into: folder, progress: progress)
    }
  }

  private func makeModel(
    _ store: OriginalStore,
    presenter: FakeSharePresenter = FakeSharePresenter(),
    runner: FakeBackgroundRunner = FakeBackgroundRunner(),
    preparingDelay: Duration = ShareModel.preparingDelay,
    strip: ShareModel.Strip? = nil
  ) -> ShareModel {
    ShareModel(
      store: store,
      presenter: presenter,
      preparingDelay: preparingDelay,
      runInBackground: runner.run,
      strip: strip
    )
  }

  private func download(_ store: OriginalStore) -> OriginalDownload {
    store.downloads.download(for: image.id, in: project)
  }

  private var key: OriginalKey { OriginalKey(project: project, image: image.id) }

  /// The name `FakeOriginals` gives the image's original.
  private var filename: String { "\(image.id.rawValue).png" }

  private func wait(until condition: () -> Bool) async {
    while !condition() { await Task.yield() }
  }

  private static let metadataWriter: @Sendable (URL) throws -> Void = { url in
    try PNGMetadataFilterTests.metadataPNG().write(to: url)
  }

  @Test func aCachedOriginalPresentsWithoutTheModal() async throws {
    let server = FakeOriginals(writeFile: Self.metadataWriter)
    let store = makeStore(server)
    _ = try await store.file(for: image.id, in: project)
    let presenter = FakeSharePresenter()
    let model = makeModel(store, presenter: presenter)
    var phases: [ShareModel.Phase] = []
    model.start(image, in: project, removingMetadata: true)
    while presenter.presented.isEmpty {
      phases.append(model.phase)
      await Task.yield()
    }
    #expect(!phases.contains { if case .working = $0 { true } else { false } })
    #expect(model.phase == .presenting(presenter.presented[0]))
    #expect(presenter.presented[0].file.url.path(percentEncoded: false).contains("/stripped/"))
    #expect(server.stats.started == 1)
  }

  @Test func showsPreparingWhileTheMacRenders() async throws {
    let server = FakeOriginals(open: false)
    let store = makeStore(server)
    let model = makeModel(store)
    model.start(image, in: project, removingMetadata: false)
    await server.wait { $0.inFlight == 1 }
    await wait { model.phase == .working(key, .fetching) }
    #expect(model.isShowingModal)
    #expect(download(store).state == .downloading)
    #expect(download(store).fraction == 0)
    model.cancel()
  }

  @Test func showsTheDownloadsProgress() async throws {
    let gate = Gate()
    let store = OriginalStore(cache: OriginalCache(directory: directory)) { _, folder, progress in
      progress(0.4)
      await gate.wait()
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try FakeOriginals.body.write(to: folder.appending(component: "42.png"))
      return OriginalFile(url: folder.appending(component: "42.png"), filename: "42.png", isPoster: false)
    }
    let model = makeModel(store)
    model.start(image, in: project, removingMetadata: false)
    await wait { download(store).fraction == 0.4 }
    #expect(model.phase == .working(key, .fetching))
    gate.open()
    await wait { handOffItem(model) != nil }
  }

  @Test func countsDownWhileTheMacIsBusy() async throws {
    let clock = ManualClock()
    let server = FakeOriginals(outcomes: [.busy(.seconds(5))])
    let store = makeStore(server) { try await clock.sleep(for: $0) }
    let model = makeModel(store)
    model.start(image, in: project, removingMetadata: false)
    await clock.waitForSleepers()
    #expect(model.phase == .working(key, .fetching))
    let message = try #require(OriginalDownloadStatus.retryMessage(for: download(store), at: .now))
    #expect(message == "Trying again in 5 s (1 of 3)")
    clock.advance(by: .seconds(5))
    await wait { handOffItem(model) != nil }
    #expect(server.stats.started == 2)
  }

  @Test func tryAgainAfterAFailureDownloadsAgain() async throws {
    let server = FakeOriginals(outcomes: [.failure(.server(status: 500, message: "Oops"))])
    let store = makeStore(server)
    let model = makeModel(store)
    model.start(image, in: project, removingMetadata: false)
    await wait { isFailed(model) }
    #expect(model.phase == .working(key, .failed(.server(status: 500, message: "Oops"))))
    #expect(model.isShowingModal)
    model.retry()
    #expect(download(store).error == nil)
    await wait { handOffItem(model) != nil }
    #expect(server.stats.started == 2)
  }

  @Test func cancellingTheOnlyWaiterStopsTheDownload() async throws {
    let server = FakeOriginals(open: false)
    let store = makeStore(server)
    let presenter = FakeSharePresenter()
    let model = makeModel(store, presenter: presenter)
    model.start(image, in: project, removingMetadata: false)
    await server.wait { $0.inFlight == 1 }
    model.cancel()
    #expect(model.phase == .idle)
    await server.wait { $0.cancelled == 1 }
    #expect(await store.waiterCount(for: image.id, in: project) == 0)
    await wait { download(store).state == .idle }
    model.modalDidDismiss()
    #expect(presenter.presented.isEmpty)
  }

  @Test func cancellingKeepsADownloadSomethingElseWaitsFor() async throws {
    let server = FakeOriginals(open: false)
    let store = makeStore(server)
    let zoom = Task { try await store.file(for: image.id, in: project) }
    while await store.waiterCount(for: image.id, in: project) != 1 { await Task.yield() }
    let presenter = FakeSharePresenter()
    let model = makeModel(store, presenter: presenter)
    model.start(image, in: project, removingMetadata: false)
    while await store.waiterCount(for: image.id, in: project) != 2 { await Task.yield() }
    model.cancel()
    while await store.waiterCount(for: image.id, in: project) != 1 { await Task.yield() }
    server.open()
    _ = try await zoom.value
    #expect(server.stats.started == 1)
    #expect(server.stats.cancelled == 0)
    #expect(presenter.presented.isEmpty)
    #expect(model.phase == .idle)
  }

  @Test func presentsOnceTheModalHasGone() async throws {
    let server = FakeOriginals(open: false)
    let store = makeStore(server)
    let presenter = FakeSharePresenter()
    let model = makeModel(store, presenter: presenter)
    model.start(image, in: project, removingMetadata: false)
    await server.wait { $0.inFlight == 1 }
    server.open()
    await wait { handOffItem(model) != nil }
    #expect(!model.isShowingModal)
    #expect(presenter.presented.isEmpty)
    model.modalDidDismiss()
    model.modalDidDismiss()
    #expect(presenter.presented.count == 1)
    let item = try #require(presenter.presented.first)
    #expect(item.file.filename == filename)
    #expect(item.title == filename)
    #expect(item.file.url == OriginalCache(directory: directory).folder(for: key).appending(component: filename))
  }

  @Test func closingTheShareSheetEndsTheShare() async throws {
    let store = makeStore(FakeOriginals())
    let presenter = FakeSharePresenter()
    let model = makeModel(store, presenter: presenter)
    model.start(image, in: project, removingMetadata: false)
    await wait { handOffItem(model) != nil }
    model.modalDidDismiss()
    #expect(!model.isIdle)
    model.start(image, in: project, removingMetadata: false)
    #expect(presenter.presented.count == 1)
    presenter.finish()
    #expect(model.phase == .idle)
    #expect(model.request == nil)
  }

  @Test func aShareThatFinishesInTheBackgroundWaitsForTheApp() async throws {
    let server = FakeOriginals(open: false)
    let store = makeStore(server)
    let model = makeModel(store)
    model.start(image, in: project, removingMetadata: false)
    await server.wait { $0.inFlight == 1 }
    model.isSceneActive = false
    server.open()
    await wait { if case .ready = model.phase { true } else { false } }
    #expect(model.isShowingModal)
    model.isSceneActive = true
    #expect(handOffItem(model) != nil)
  }

  @Test func aDownloadCutOffInTheBackgroundStartsAgainOnReturn() async throws {
    let server = FakeOriginals(open: false)
    let store = makeStore(server)
    let runner = FakeBackgroundRunner()
    let model = makeModel(store, runner: runner)
    model.start(image, in: project, removingMetadata: false)
    await server.wait { $0.inFlight == 1 }
    model.isSceneActive = false
    runner.expire()
    await server.wait { $0.cancelled == 1 }
    await wait { download(store).state == .idle }
    #expect(model.phase == .working(key, .fetching))
    #expect(runner.runs == 1)

    model.isSceneActive = true
    await server.wait { $0.started == 2 }
    #expect(runner.runs == 2)
    server.open()
    await wait { handOffItem(model) != nil }
  }

  @Test func resumesOnlyOnce() async throws {
    let server = FakeOriginals(open: false)
    let store = makeStore(server)
    let runner = FakeBackgroundRunner()
    let model = makeModel(store, runner: runner)
    model.start(image, in: project, removingMetadata: false)
    await server.wait { $0.inFlight == 1 }
    model.isSceneActive = false
    runner.expire()
    await server.wait { $0.cancelled == 1 }
    model.isSceneActive = true
    await server.wait { $0.inFlight == 1 && $0.started == 2 }
    model.isSceneActive = false
    runner.expire()
    await wait { isFailed(model) }
    #expect(model.phase == .working(key, .failed(.unreachable(.networkConnectionLost))))
  }

  @Test func cancellingWhileAwayDoesNotStartAgainOnReturn() async throws {
    let server = FakeOriginals(open: false)
    let store = makeStore(server)
    let runner = FakeBackgroundRunner()
    let model = makeModel(store, runner: runner)
    model.start(image, in: project, removingMetadata: false)
    await server.wait { $0.inFlight == 1 }
    model.isSceneActive = false
    runner.expire()
    await server.wait { $0.cancelled == 1 }
    await wait { download(store).state == .idle }
    model.cancel()
    model.isSceneActive = true
    for _ in 0..<50 { await Task.yield() }
    #expect(model.phase == .idle)
    #expect(runner.runs == 1)
    #expect(server.stats.started == 1)
  }

  @Test func aConnectionLostWhileAwayAlsoResumes() async throws {
    let server = FakeOriginals(open: false, outcomes: [.failure(.unreachable(.networkConnectionLost))])
    let store = makeStore(server)
    let model = makeModel(store)
    model.start(image, in: project, removingMetadata: false)
    await server.wait { $0.inFlight == 1 }
    model.isSceneActive = false
    model.isSceneActive = true
    server.open()
    await wait { handOffItem(model) != nil }
    #expect(server.stats.started == 2)
  }

  @Test func aForegroundFailureWaitsForTryAgain() async throws {
    let server = FakeOriginals(outcomes: [.failure(.unreachable(.networkConnectionLost))])
    let store = makeStore(server)
    let model = makeModel(store)
    model.start(image, in: project, removingMetadata: false)
    await wait { isFailed(model) }
    #expect(server.stats.started == 1)
  }

  @Test func cancellingAFailedShareClearsTheError() async throws {
    let server = FakeOriginals(outcomes: [.failure(.notFound(code: "image_not_found"))])
    let store = makeStore(server)
    let model = makeModel(store)
    model.start(image, in: project, removingMetadata: false)
    await wait { isFailed(model) }
    #expect(download(store).error == .notFound(code: "image_not_found"))
    model.cancel()
    #expect(download(store).error == nil)
    #expect(model.phase == .idle)
  }

  @Test func closingTheModalSomeOtherWayCancels() async throws {
    let server = FakeOriginals(open: false)
    let store = makeStore(server)
    let presenter = FakeSharePresenter()
    let model = makeModel(store, presenter: presenter)
    model.start(image, in: project, removingMetadata: false)
    await server.wait { $0.inFlight == 1 }
    model.modalDidDismiss()
    #expect(model.phase == .idle)
    await server.wait { $0.cancelled == 1 }
    #expect(presenter.presented.isEmpty)
  }

  @Test func aSecondStartIsIgnored() async throws {
    let server = FakeOriginals(open: false)
    let store = makeStore(server)
    let model = makeModel(store)
    model.start(image, in: project, removingMetadata: false)
    model.start(FakeProject.image(7), in: project, removingMetadata: false)
    await server.wait { $0.inFlight == 1 }
    for _ in 0..<50 { await Task.yield() }
    #expect(server.stats.started == 1)
    #expect(await store.waiterCount(for: image.id, in: project) == 1)
    #expect(model.request?.image == image)
    model.cancel()
  }
}

extension ShareModelTests {
  @Test func titlesAVideosPosterFrame() async throws {
    let still = FakeProject.image(3)
    let video = GalleryImage(
      id: still.id,
      kind: .video,
      width: still.width,
      height: still.height,
      createdAt: still.createdAt,
      prompt: still.prompt,
      negativePrompt: "",
      model: still.model,
      seed: still.seed,
      rating: 0,
      isVideo: true,
      video: VideoInfo(durationSeconds: 4.5, frameCount: 108, fps: 24, imported: false),
      isDepthMap: false
    )
    let store = makeStore(FakeOriginals())
    let model = makeModel(store)
    model.start(video, in: project, removingMetadata: false)
    await wait { handOffItem(model) != nil }
    #expect(handOffItem(model)?.title == "Poster Frame · \(video.id.rawValue).png")
  }

  @Test func sharesTheStrippedCopyWhenRemovingMetadata() async throws {
    let store = makeStore(FakeOriginals(writeFile: Self.metadataWriter))
    let model = makeModel(store)
    model.start(image, in: project, removingMetadata: true)
    await wait { handOffItem(model) != nil }
    let item = try #require(handOffItem(model))
    #expect(item.file.filename == filename)
    #expect(item.file.url.deletingLastPathComponent().lastPathComponent == "stripped")
    let types = try PNGMetadataFilter.chunks(of: Data(contentsOf: item.file.url)).map(\.type)
    #expect(!types.contains("tEXt"))
    #expect(!types.contains("iTXt"))
    #expect(!types.contains("eXIf"))
    #expect(types.contains("iCCP"))
  }

  @Test func sharesTheOriginalWhenKeepingMetadata() async throws {
    let store = makeStore(FakeOriginals(writeFile: Self.metadataWriter))
    let model = makeModel(store)
    model.start(image, in: project, removingMetadata: false)
    await wait { handOffItem(model) != nil }
    let item = try #require(handOffItem(model))
    #expect(item.file.url == OriginalCache(directory: directory).folder(for: key).appending(component: filename))
    let types = try PNGMetadataFilter.chunks(of: Data(contentsOf: item.file.url)).map(\.type)
    #expect(types.contains("tEXt"))
  }

  @Test func slowStrippingOfACachedOriginalShowsPreparing() async throws {
    let store = makeStore(FakeOriginals())
    _ = try await store.file(for: image.id, in: project)
    let gate = Gate()
    let presenter = FakeSharePresenter()
    let model = makeModel(store, presenter: presenter, preparingDelay: .milliseconds(20)) { file, _ in
      await gate.wait()
      return file
    }
    model.start(image, in: project, removingMetadata: true)
    #expect(model.phase == .checking(key))
    #expect(!model.isShowingModal)
    await wait { model.phase == .working(key, .preparing) }
    #expect(model.isShowingModal)
    gate.open()
    await wait { handOffItem(model) != nil }
    model.modalDidDismiss()
    #expect(presenter.presented.count == 1)
  }

  @Test func aStrippingFailureOffersTryAgain() async throws {
    let store = makeStore(FakeOriginals())
    let model = makeModel(store)
    model.start(image, in: project, removingMetadata: true)
    await wait { isFailed(model) }
    let error = try #require(failure(model))
    #expect(error.title == GalleryError.invalidResponse("").title)
  }
}

extension ShareModelTests {
  private func handOffItem(_ model: ShareModel) -> ShareItem? {
    if case .handingOff(let item) = model.phase { item } else { nil }
  }

  private func isFailed(_ model: ShareModel) -> Bool {
    failure(model) != nil
  }

  private func failure(_ model: ShareModel) -> GalleryError? {
    if case .working(_, .failed(let error)) = model.phase { error } else { nil }
  }
}
