import Foundation
import Synchronization
import Testing

@testable import AtelierGallery

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct GridModelFilterTests {
  private static let fiveStars = GalleryFilter(ratings: [5])

  private func model(
    _ project: FakeProject,
    prefetches: PrefetchLog? = nil,
    ratings: RatingEditor = RatingEditor(write: RatingEditor.readOnly),
    filter: GalleryFilter = GalleryFilter()
  ) -> GridModel {
    GridModel(
      project: ProjectID("UG9ydHJhaXRz"),
      loadPage: { cursor, limit in try await project.page(cursor: cursor, limit: limit) },
      prefetch: { ids, _ in prefetches?.batches.append(ids) },
      cancelPrefetches: { prefetches?.cancels += 1 },
      ratings: ratings,
      filter: filter
    )
  }

  private func wait(until condition: () -> Bool) async {
    while !condition() { await Task.yield() }
  }

  @Test func aFilterLoadsTheWholeProjectInFullPages() async {
    let project = FakeProject(count: 1200, image: { FakeProject.mixed($0) })
    let model = model(project, filter: Self.fiveStars)
    await model.loadFirstPage()
    #expect(project.cursors == [nil, "500", "1000"])
    #expect(project.limits == [500, 500, 500])
    #expect(!model.canLoadMore)
    #expect(model.allImages.count == 1200)
    #expect(model.images.map(\.id) == (0..<1200).filter { $0 % 6 == 5 }.map { FakeProject.image($0).id })
    #expect(model.index(of: FakeProject.image(11).id) == 1)
    #expect(model.index(of: FakeProject.image(10).id) == nil)
  }

  @Test func turningAFilterOnLoadsTheRestAndOffKeepsTheOrder() async {
    let project = FakeProject(count: 700, image: { FakeProject.mixed($0) })
    let model = model(project)
    await model.loadFirstPage()
    model.apply(GalleryFilter(kind: .videos))
    await model.loadAll()
    #expect(project.limits == [200, 500])
    #expect(project.cursors == [nil, "200"])
    #expect(model.images.allSatisfy { $0.isVideo })
    #expect(model.images.count == 41)

    model.apply(GalleryFilter())
    #expect(model.images.map(\.id) == (0..<700).map { FakeProject.image($0).id })
    #expect(model.index(of: FakeProject.image(699).id) == 699)
  }

  @Test func aPageFromBeforeAFilterChangeIsDropped() async {
    let project = FakeProject(count: 300, holdsRequests: true)
    let model = model(project)
    let first = Task { await model.loadFirstPage() }
    await project.waitUntilHolding()
    model.apply(GalleryFilter(kind: .images))
    await project.waitUntilHolding(2)
    project.release()
    await first.value
    #expect(model.allImages.isEmpty)

    project.release()
    await model.loadAll()
    #expect(project.cursors == [nil, nil])
    #expect(project.limits == [200, 500])
    #expect(model.allImages.count == 300)
    #expect(model.images.count == 300)
  }

  @Test func aPageFromBeforeARefreshIsDropped() async {
    let held = FakeProject(count: 1000, holdsRequests: true)
    let refreshing = GridModel(
      project: ProjectID("UG9ydHJhaXRz"),
      loadPage: { cursor, limit in try await held.page(cursor: cursor, limit: limit) }
    )
    let firstPage = Task { await refreshing.loadFirstPage() }
    await held.waitUntilHolding()
    held.release()
    await firstPage.value
    let next = Task { await refreshing.loadNextPage() }
    await held.waitUntilHolding()
    let refresh = Task { await refreshing.refresh() }
    await held.waitUntilHolding(2)
    held.release()
    await next.value
    #expect(refreshing.allImages.count == 200)
    held.release()
    await refresh.value
    #expect(held.cursors == [nil, "200", nil])
    #expect(refreshing.allImages.count == 200)
    #expect(refreshing.canLoadMore)
  }

  @Test func refreshAppliesTheFilterAgain() async {
    let project = FakeProject(count: 600, image: { FakeProject.mixed($0) })
    let model = model(project, filter: Self.fiveStars)
    await model.loadFirstPage()
    let rated = model.images[0].id
    model.setLocalRating(2, for: rated)
    await model.refresh()
    await model.loadAll()
    #expect(project.limits == [500, 500, 500, 500])
    #expect(model.images.count == 100)
    #expect(model.images.allSatisfy { $0.rating == 5 })
  }

  @Test func unshownWaitsForTheWholeFilteredListAfterARefresh() async {
    let project = FakeProject(count: 1200, image: { FakeProject.mixed($0) })
    let model = model(project, filter: Self.fiveStars)
    await model.loadFirstPage()
    await model.refresh()
    let matching = FakeProject.image(1199).id
    let hidden = FakeProject.image(1198).id
    #expect(await model.unshown(among: [matching, hidden]) == [hidden])
    #expect(model.index(of: matching) != nil)
  }

  @Test func anImageRatedOutOfTheFilterStaysUntilTheFilterChanges() async {
    let model = model(FakeProject(count: 60, image: { FakeProject.mixed($0) }), filter: Self.fiveStars)
    await model.loadFirstPage()
    let rated = FakeProject.image(5).id
    #expect(model.images.count == 10)

    model.setLocalRating(3, for: rated)
    #expect(model.images.count == 10)
    #expect(model.image(withID: rated)?.rating == 3)
    #expect(model.allImages[5].rating == 3)

    model.apply(GalleryFilter(ratings: [4, 5]))
    #expect(model.index(of: rated) == nil)
    #expect(model.images.count == 19)
    model.apply(GalleryFilter(ratings: [3, 5]))
    #expect(model.index(of: rated) == 1)
  }

  @Test func theMacsCopyUpdatesBothLists() async {
    let model = model(FakeProject(count: 60, image: { FakeProject.mixed($0) }), filter: Self.fiveStars)
    await model.loadFirstPage()
    var saved = FakeProject.mixed(5)
    saved.rating = 1
    model.replace(saved)
    #expect(model.images[0].rating == 1)
    #expect(model.allImages[5].rating == 1)
  }

  @Test func aPendingRatingCountsWhenAPageArrives() async {
    let ratings = RatingEditor(write: RatingEditor.readOnly, clock: ManualClock())
    let model = model(FakeProject(count: 100), ratings: ratings)
    await model.loadFirstPage()
    let rated = FakeProject.image(10).id
    ratings.set(4, for: rated)
    model.apply(GalleryFilter(ratings: [4]))
    await model.loadAll()
    #expect(model.images.map(\.id) == [rated])

    await model.refresh()
    #expect(model.images.map(\.id) == [rated])
    #expect(model.images.first?.rating == 4)
  }

  @Test func prefetchingCoversOnlyFilteredImages() async {
    let prefetches = PrefetchLog()
    let model = model(FakeProject(count: 600, image: { FakeProject.mixed($0) }), prefetches: prefetches, filter: Self.fiveStars)
    model.thumbnailSpec = GridThumbnailSpec(cellPixels: 300)
    await model.loadFirstPage()
    model.noteVisible(model.images[0..<20].map(\.id))
    #expect(prefetches.batches.last == model.images[20..<60].map(\.id))
    #expect(prefetches.batches.joined().allSatisfy { id in model.image(withID: id)?.rating == 5 })
  }

  @Test func changingTheFilterCancelsPrefetchesAndForgetsWhatWasOnScreen() async {
    let prefetches = PrefetchLog()
    let model = model(FakeProject(count: 300, image: { FakeProject.mixed($0) }), prefetches: prefetches)
    model.thumbnailSpec = GridThumbnailSpec(cellPixels: 300)
    await model.loadFirstPage()
    model.noteVisible((10..<30).map { FakeProject.image($0).id })
    model.noteViewing(FakeProject.image(20).id)
    #expect(model.firstVisibleImage != nil)

    model.apply(Self.fiveStars)
    #expect(prefetches.cancels == 1)
    #expect(model.firstVisibleImage == nil)
    #expect(model.focusedImage == nil)
    await model.loadAll()

    model.noteVisible(model.images[0..<20].map(\.id))
    #expect(prefetches.batches.count == 2)
    model.apply(Self.fiveStars)
    #expect(prefetches.cancels == 1)
  }

  @Test func aFailedFullLoadResumesOnRetry() async {
    let project = FakeProject(count: 1200, failure: GalleryError.unreachable(.timedOut), successes: 1, failures: 1)
    let model = model(project, filter: GalleryFilter(kind: .images))
    await model.loadFirstPage()
    #expect(model.error == .unreachable(.timedOut))
    #expect(model.allImages.count == 500)

    model.retry()
    await model.loadAll()
    #expect(model.error == nil)
    #expect(model.allImages.count == 1200)
    #expect(project.cursors == [nil, "500", "500", "1000"])
  }

  @Test func turningTheFilterOffBeforeTheFirstPageStillLoadsIt() async {
    let project = FakeProject(count: 300, holdsRequests: true)
    let model = model(project, filter: Self.fiveStars)
    let first = Task { await model.loadFirstPage() }
    await project.waitUntilHolding()
    model.apply(GalleryFilter())
    await project.waitUntilHolding(2)
    project.release()
    project.release()
    await first.value
    await wait { model.allImages.count == 200 }
    #expect(project.limits == [500, 200])
    #expect(model.images.count == 200)
  }

  @Test func selectingEveryRatingChangesNothing() async {
    let prefetches = PrefetchLog()
    let project = FakeProject(count: 300)
    let model = model(project, prefetches: prefetches)
    await model.loadFirstPage()
    model.apply(GalleryFilter(ratings: Set(0...5)))
    model.apply(GalleryFilter())
    #expect(prefetches.cancels == 0)
    #expect(project.cursors == [nil])
  }

  @Test func aFilterChangeDuringARefreshRefreshesAgain() async {
    let project = FakeProject(count: 300, holdsRequests: true)
    let model = model(project)
    let first = Task { await model.loadFirstPage() }
    await project.waitUntilHolding()
    project.release()
    await first.value

    let refresh = Task { await model.refresh() }
    await project.waitUntilHolding()
    model.apply(GalleryFilter(kind: .images))
    #expect(model.isLoadingPage)
    await project.waitUntilHolding(2)
    project.release()
    await refresh.value
    project.release()
    await wait { model.allImages.count == 300 }
    #expect(project.cursors == [nil, nil, nil])
    #expect(project.limits == [200, 200, 500])
  }

  @Test(arguments: [
    (["A": "A"], [nil, "A"]),
    (["A": "B", "B": "A"], [nil, "A", "B"]),
  ])
  func aFullLoadStopsAtACursorAlreadyFollowed(next: [String: String], expected: [String?]) async {
    let pages = CyclingPages(next: next)
    let model = GridModel(
      project: ProjectID("UG9ydHJhaXRz"),
      loadPage: { cursor, _ in pages.page(cursor: cursor) },
      filter: Self.fiveStars
    )
    await model.loadFirstPage()
    #expect(pages.cursors == expected)
  }
}

/// Serves ten new images per request whatever the cursor, starting at cursor "A" and then following `next`.
nonisolated final class CyclingPages: Sendable {
  private let next: [String: String]
  private let requests = Mutex<[String?]>([])

  init(next: [String: String]) {
    self.next = next
  }

  var cursors: [String?] { requests.withLock { $0 } }

  func page(cursor: String?) -> ImagePage {
    let count = requests.withLock { requests in
      requests.append(cursor)
      return requests.count
    }
    let images = ((count - 1) * 10..<count * 10).map { FakeProject.image($0) }
    let nextCursor = cursor.map { next[$0] } ?? "A"
    return ImagePage(images: images, nextCursor: nextCursor, total: 1000)
  }
}
