import Foundation
import Synchronization
import Testing

@testable import AtelierGallery

/// Serves a project of `count` images in pages, recording each request's cursor and limit. With a `failure`,
/// `failures` requests throw it once `successes` requests have succeeded. Held requests wait in order for `release()`.
nonisolated final class FakeProject: Sendable {
  private struct State {
    var cursors: [String?] = []
    var limits: [Int] = []
    var gates: [CheckedContinuation<Void, Never>] = []
    var holds = false
    var successesLeft = 0
    var failuresLeft = 0
  }

  let count: Int
  private let state = Mutex(State())
  private let overlap: Int
  private let failure: (any Error)?
  private let makeImage: @Sendable (Int) -> GalleryImage

  init(
    count: Int,
    overlap: Int = 0,
    failure: (any Error)? = nil,
    successes: Int = 0,
    failures: Int = .max,
    holdsRequests: Bool = false,
    image: @escaping @Sendable (Int) -> GalleryImage = { FakeProject.image($0) }
  ) {
    self.count = count
    self.overlap = overlap
    self.failure = failure
    makeImage = image
    state.withLock {
      $0.holds = holdsRequests
      $0.successesLeft = successes
      $0.failuresLeft = failure == nil ? 0 : failures
    }
  }

  var cursors: [String?] { state.withLock { $0.cursors } }
  var limits: [Int] { state.withLock { $0.limits } }
  var heldCount: Int { state.withLock { $0.gates.count } }
  var isHolding: Bool { heldCount > 0 }

  /// Rated `index % 6`, with every 17th image a video and every 7th a depth map, like the demo library.
  static func mixed(_ index: Int) -> GalleryImage {
    image(index, rating: index % 6, isVideo: index % 17 == 16, isDepthMap: index % 7 == 6)
  }

  static func image(_ index: Int, rating: Int = 0, isVideo: Bool = false, isDepthMap: Bool = false) -> GalleryImage {
    GalleryImage(
      id: ImageID(String(100_000 - index)),
      kind: isVideo ? .video : .image,
      width: 1024,
      height: 1024,
      createdAt: Date(timeIntervalSince1970: 1_797_000_000 - Double(index)),
      prompt: "Image \(index)",
      negativePrompt: "",
      model: "H3 Image",
      seed: index,
      rating: rating,
      isVideo: isVideo,
      video: nil,
      isDepthMap: isDepthMap
    )
  }

  func page(cursor: String?, limit: Int) async throws -> ImagePage {
    let holds = state.withLock {
      $0.cursors.append(cursor)
      $0.limits.append(limit)
      return $0.holds
    }
    if holds {
      await withCheckedContinuation { continuation in state.withLock { $0.gates.append(continuation) } }
    }
    let fails = state.withLock { state -> Bool in
      if state.successesLeft > 0 {
        state.successesLeft -= 1
        return false
      }
      guard state.failuresLeft > 0 else { return false }
      state.failuresLeft -= 1
      return true
    }
    if fails, let failure { throw failure }
    let start = max((cursor.flatMap(Int.init) ?? 0) - overlap, 0)
    let end = min(start + limit, count)
    let images = (start..<end).map(makeImage)
    return ImagePage(images: images, nextCursor: end < count ? String(end) : nil, total: count)
  }

  /// Lets the oldest held request go on.
  func release() {
    let gate = state.withLock { state -> CheckedContinuation<Void, Never>? in
      state.gates.isEmpty ? nil : state.gates.removeFirst()
    }
    gate?.resume()
  }

  func waitUntilHolding(_ count: Int = 1) async {
    while heldCount < count { await Task.yield() }
  }
}

final class PrefetchLog {
  var batches: [[ImageID]] = []
  var cancels = 0
}

@MainActor
struct GridModelTests {
  private func model(_ project: FakeProject, prefetches: PrefetchLog? = nil) -> GridModel {
    GridModel(
      project: ProjectID("UG9ydHJhaXRz"),
      loadPage: { cursor, limit in try await project.page(cursor: cursor, limit: limit) },
      prefetch: { ids, _ in prefetches?.batches.append(ids) },
      cancelPrefetches: { prefetches?.cancels += 1 }
    )
  }

  @Test func loadsTheFirstPage() async {
    let project = FakeProject(count: 500)
    let model = model(project)
    await model.loadFirstPage()
    #expect(model.images.count == GridModel.pageSize)
    #expect(model.total == 500)
    #expect(model.loadState == .loaded)
    #expect(model.canLoadMore)
    #expect(project.cursors == [nil])
  }

  @Test func pagesThroughToTheEnd() async {
    let project = FakeProject(count: 450)
    let model = model(project)
    await model.loadFirstPage()
    await model.loadNextPage()
    await model.loadNextPage()
    await model.loadNextPage()
    #expect(model.images.count == 450)
    #expect(!model.canLoadMore)
    #expect(project.cursors == [nil, "200", "400"])
    #expect(model.images.map(\.id) == (0..<450).map { FakeProject.image($0).id })
  }

  @Test func dropsImagesAlreadyLoaded() async {
    let project = FakeProject(count: 300, overlap: 50)
    let model = model(project)
    await model.loadFirstPage()
    await model.loadNextPage()
    #expect(model.images.count == 300)
    #expect(Set(model.images.map(\.id)).count == 300)
    #expect(model.index(of: FakeProject.image(299).id) == 299)
  }

  @Test func onlyOnePageLoadsAtATime() async {
    let project = FakeProject(count: 1000, holdsRequests: true)
    let model = model(project)
    let first = Task { await model.loadFirstPage() }
    await project.waitUntilHolding()
    project.release()
    await first.value

    let second = Task { await model.loadNextPage() }
    await project.waitUntilHolding()
    #expect(model.isLoadingPage)
    let nearTheEnd = (190..<200).map { FakeProject.image($0).id }
    model.noteVisible(nearTheEnd)
    model.noteViewing(nearTheEnd[9])
    project.release()
    await second.value
    #expect(project.cursors == [nil, "200"])
    #expect(model.images.count == 2 * GridModel.pageSize)
  }

  @Test func scrollingNearTheEndLoadsTheNextPage() async {
    let project = FakeProject(count: 1000)
    let model = model(project)
    await model.loadFirstPage()

    model.noteVisible((100..<120).map { FakeProject.image($0).id })
    #expect(!model.isLoadingPage)

    model.noteVisible((125..<145).map { FakeProject.image($0).id })
    #expect(model.isLoadingPage)
    model.noteVisible((126..<146).map { FakeProject.image($0).id })
    await model.loadNextPage()
    #expect(project.cursors == [nil, "200"])
    #expect(model.images.count == 400)
  }

  @Test func prefetchesTheNextTwoScreens() async {
    let prefetches = PrefetchLog()
    let model = model(FakeProject(count: 500), prefetches: prefetches)
    model.thumbnailSpec = GridThumbnailSpec(cellPixels: 300)
    await model.loadFirstPage()

    model.noteVisible((10..<30).map { FakeProject.image($0).id })
    #expect(prefetches.batches.last == (30..<70).map { FakeProject.image($0).id })

    model.noteVisible((10..<30).map { FakeProject.image($0).id })
    #expect(prefetches.batches.count == 1)

    model.noteVisible((5..<25).map { FakeProject.image($0).id })
    #expect(prefetches.batches.last == (0..<5).reversed().map { FakeProject.image($0).id })
  }

  @Test func largeThumbnailsPrefetchOneScreen() async {
    let prefetches = PrefetchLog()
    let model = model(FakeProject(count: 500), prefetches: prefetches)
    model.thumbnailSpec = GridThumbnailSpec(cellPixels: 600)
    await model.loadFirstPage()
    model.noteVisible((10..<16).map { FakeProject.image($0).id })
    #expect(prefetches.batches.last == (16..<22).map { FakeProject.image($0).id })
  }

  @Test func aNewSpecOrStoppingPrefetchesTheSameRangeAgain() async {
    let prefetches = PrefetchLog()
    let model = model(FakeProject(count: 500), prefetches: prefetches)
    model.thumbnailSpec = GridThumbnailSpec(cellPixels: 300)
    await model.loadFirstPage()
    let visible = (10..<30).map { FakeProject.image($0).id }
    model.noteVisible(visible)
    model.thumbnailSpec = GridThumbnailSpec(cellPixels: 200)
    model.noteVisible(visible)
    #expect(prefetches.batches.count == 2)

    model.stopPrefetching()
    #expect(prefetches.cancels == 1)
    model.noteVisible(visible)
    #expect(prefetches.batches.count == 3)
  }

  @Test func projectNotFoundMarksTheProjectGone() async {
    let model = model(FakeProject(count: 10, failure: GalleryError.notFound(code: "project_not_found")))
    await model.loadFirstPage()
    #expect(model.isProjectGone)
    #expect(model.error == .notFound(code: "project_not_found"))
    #expect(!model.canLoadMore)
  }

  @Test func otherFailuresStopAutomaticLoadsUntilRetry() async {
    let project = FakeProject(count: 10, failure: GalleryError.unreachable(.timedOut))
    let model = model(project)
    await model.loadFirstPage()
    #expect(!model.isProjectGone)
    #expect(model.error == .unreachable(.timedOut))

    model.noteVisible([])
    #expect(!model.isLoadingPage)
    model.retry()
    #expect(model.isLoadingPage)
    await model.loadNextPage()
    #expect(project.cursors == [nil, nil])
  }

  @Test func ensureLoadedPagesUntilTheImageArrives() async {
    let project = FakeProject(count: 1000)
    let model = model(project)
    #expect(await model.ensureLoaded(FakeProject.image(650).id))
    #expect(model.images.count == 800)
    #expect(await model.ensureLoaded(ImageID("missing")) == false)
    #expect(model.images.count == 1000)
  }

  @Test func ensureLoadedGivesUpWhenAPageBringsNothing() async {
    struct Unexpected: Error {}
    let model = model(FakeProject(count: 10, failure: Unexpected()))
    #expect(await model.ensureLoaded(FakeProject.image(5).id) == false)
    #expect(model.error == nil)
  }

  @Test func viewerPagingNearTheEndLoadsMore() async {
    let project = FakeProject(count: 1000)
    let model = model(project)
    await model.loadFirstPage()
    model.noteViewing(FakeProject.image(150).id)
    #expect(model.focusedImage == FakeProject.image(150).id)
    #expect(!model.isLoadingPage)
    model.noteViewing(FakeProject.image(195).id)
    #expect(model.isLoadingPage)
  }

  @Test func refreshReplacesTheList() async {
    let project = FakeProject(count: 500)
    let model = model(project)
    await model.loadFirstPage()
    await model.loadNextPage()
    await model.refresh()
    #expect(model.images.count == GridModel.pageSize)
    #expect(project.cursors == [nil, "200", nil])
  }

  @Test func unshownPagesBackInImagesPastTheFirstPageAfterARefresh() async {
    let project = FakeProject(count: 500)
    let model = model(project)
    await model.loadFirstPage()
    await model.loadNextPage()
    await model.refresh()
    let kept: Set = [FakeProject.image(10).id, FakeProject.image(350).id]
    #expect(await model.unshown(among: kept).isEmpty)
    #expect(model.index(of: FakeProject.image(350).id) == 350)
    #expect(model.canLoadMore)
  }

  @Test func unshownNamesOnlyWhatTheWholeListLacks() async {
    let model = model(FakeProject(count: 500))
    await model.refresh()
    let gone = ImageID("gone")
    #expect(await model.unshown(among: [FakeProject.image(10).id, gone]) == [gone])
    #expect(model.images.count == 500)
  }

  @Test func unshownNamesNothingWhenLoadingStopsEarly() async {
    let model = model(FakeProject(count: 500, failure: GalleryError.unreachable(.timedOut), successes: 1))
    await model.refresh()
    #expect(await model.unshown(among: [FakeProject.image(450).id]).isEmpty)
    #expect(model.error == .unreachable(.timedOut))
  }
}
