import Foundation
import Synchronization
import Testing

@testable import AtelierGallery

/// Serves a project of `count` images in pages, recording each request's cursor. With a `failure`, `failures`
/// requests throw it once `successes` requests have succeeded.
nonisolated final class FakeProject: Sendable {
  private struct State {
    var cursors: [String?] = []
    var gate: CheckedContinuation<Void, Never>?
    var holds = false
    var successesLeft = 0
    var failuresLeft = 0
  }

  let count: Int
  private let state = Mutex(State())
  private let overlap: Int
  private let failure: (any Error)?

  init(count: Int, overlap: Int = 0, failure: (any Error)? = nil, successes: Int = 0, failures: Int = .max, holdsRequests: Bool = false) {
    self.count = count
    self.overlap = overlap
    self.failure = failure
    state.withLock {
      $0.holds = holdsRequests
      $0.successesLeft = successes
      $0.failuresLeft = failure == nil ? 0 : failures
    }
  }

  var cursors: [String?] { state.withLock { $0.cursors } }
  var isHolding: Bool { state.withLock { $0.gate != nil } }

  static func image(_ index: Int) -> GalleryImage {
    GalleryImage(
      id: ImageID(String(100_000 - index)),
      kind: .image,
      width: 1024,
      height: 1024,
      createdAt: Date(timeIntervalSince1970: 1_797_000_000 - Double(index)),
      prompt: "Image \(index)",
      negativePrompt: "",
      model: "H3 Image",
      seed: index,
      rating: 0,
      isVideo: false,
      video: nil,
      isDepthMap: false
    )
  }

  func page(cursor: String?, limit: Int) async throws -> ImagePage {
    let holds = state.withLock {
      $0.cursors.append(cursor)
      return $0.holds
    }
    if holds {
      await withCheckedContinuation { continuation in state.withLock { $0.gate = continuation } }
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
    let images = (start..<end).map(Self.image)
    return ImagePage(images: images, nextCursor: end < count ? String(end) : nil, total: count)
  }

  func release() {
    let gate = state.withLock { state -> CheckedContinuation<Void, Never>? in
      defer { state.gate = nil }
      return state.gate
    }
    gate?.resume()
  }

  func waitUntilHolding() async {
    while !isHolding { await Task.yield() }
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
      project: ProjectID("TGlyYQ"),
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
}
