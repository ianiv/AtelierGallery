import Foundation
import Observation

/// One project's images, paged in from the Mac and shared by the grid and the viewer.
///
/// `allImages` is everything loaded so far; `images` is the part of it the filter lets through, and is what the grid,
/// the viewer and prefetching use. Whether an image passes is decided when the filter is applied or its page arrives,
/// not when its rating changes, so an image rated out of the filter stays until the filter changes or the list
/// reloads. While a filter is on, the whole project loads.
@Observable
final class GridModel {
  typealias PageLoader = @Sendable (_ cursor: String?, _ limit: Int) async throws -> ImagePage
  typealias Prefetcher = (_ images: [ImageID], _ spec: GridThumbnailSpec) -> Void

  enum LoadState: Equatable {
    case idle
    case loading
    case loaded
    case failed(GalleryError)
  }

  static let pageSize = 200
  /// The largest page the Mac serves, used while a filter is on.
  static let fullPageSize = 500
  /// The next page loads once the last visible image is this close to the end of what's loaded.
  static let loadAhead = 60
  static let viewerLoadAhead = 10
  static let prefetchScreens = 2
  /// Large thumbnails are several times the bytes of small ones, so fewer are fetched ahead.
  static let largePrefetchScreens = 1

  let project: ProjectID
  let ratings: RatingEditor
  private(set) var images: [GalleryImage] = []
  private(set) var allImages: [GalleryImage] = []
  private(set) var filter: GalleryFilter
  private(set) var total: Int?
  private(set) var loadState = LoadState.idle
  private(set) var isProjectGone = false
  /// The image the viewer is showing, so the grid can bring it on screen before the zoom back to it.
  private(set) var focusedImage: ImageID?
  var thumbnailSpec: GridThumbnailSpec? {
    didSet { prefetchedRange = nil }
  }

  @ObservationIgnored private var indices: [ImageID: Int] = [:]
  @ObservationIgnored private var allIndices: [ImageID: Int] = [:]
  @ObservationIgnored private var loadAllTask: Task<Void, Never>?
  /// Set while a refresh waits for its first page, so a filter change that drops the page can refresh again.
  @ObservationIgnored private var isRefreshing = false
  @ObservationIgnored private var nextCursor: String?
  @ObservationIgnored private var hasLoadedFirstPage = false
  @ObservationIgnored private var pageTask: Task<Void, Never>?
  @ObservationIgnored private var generation = 0
  @ObservationIgnored private var mostlyVisibleIDs: Set<ImageID> = []
  @ObservationIgnored private var visibleRange: ClosedRange<Int>?
  @ObservationIgnored private var prefetchedRange: Range<Int>?
  @ObservationIgnored private let loadPage: PageLoader
  @ObservationIgnored private let prefetch: Prefetcher
  @ObservationIgnored private let cancelPrefetches: () -> Void

  init(
    project: ProjectID,
    loadPage: @escaping PageLoader,
    prefetch: @escaping Prefetcher = { _, _ in },
    cancelPrefetches: @escaping () -> Void = {},
    ratings: RatingEditor = RatingEditor(write: RatingEditor.readOnly),
    filter: GalleryFilter = GalleryFilter()
  ) {
    self.project = project
    self.filter = filter
    self.loadPage = loadPage
    self.prefetch = prefetch
    self.cancelPrefetches = cancelPrefetches
    self.ratings = ratings
    ratings.grid = self
  }

  convenience init(project: ProjectID, context: GalleryContext, ratings: RatingEditor, filter: GalleryFilter) {
    let client = context.client
    let pipeline = context.thumbnails
    self.init(
      project: project,
      loadPage: { cursor, limit in try await client.images(in: project, cursor: cursor, limit: limit) },
      prefetch: { ids, spec in
        let keys = ids.map { context.thumbnailKey($0, in: project, size: spec.size) }
        Task { await pipeline.prefetch(keys, maxPixel: spec.maxPixel) }
      },
      cancelPrefetches: {
        Task { await pipeline.cancelPrefetches() }
      },
      ratings: ratings,
      filter: filter
    )
  }

  var error: GalleryError? {
    if case .failed(let error) = loadState { error } else { nil }
  }

  var isLoadingPage: Bool { loadState == .loading }

  var canLoadMore: Bool {
    !isProjectGone && (!hasLoadedFirstPage || nextCursor != nil)
  }

  func index(of image: ImageID) -> Int? {
    indices[image]
  }

  func image(withID id: ImageID) -> GalleryImage? {
    indices[id].map { images[$0] }
  }

  // MARK: - Loading

  func loadFirstPage() async {
    guard !hasLoadedFirstPage else { return }
    if filter.isActive {
      await loadAll()
    } else {
      await loadNextPage()
    }
  }

  /// Pages in the rest of the project, in pages as large as the Mac serves. Stops at a failure, and when the list is
  /// refreshed or the filter changes.
  func loadAll() async {
    if loadAllTask == nil {
      let generation = generation
      loadAllTask = Task {
        await self.pageThroughAll(generation: generation)
        if generation == self.generation { self.loadAllTask = nil }
      }
    }
    await loadAllTask?.value
  }

  /// Loads the next page, or waits for the one already loading. Only one page request is ever in flight.
  func loadNextPage() async {
    if pageTask == nil {
      guard canLoadMore else { return }
      startPageLoad()
    }
    await pageTask?.value
  }

  /// Clears a failure and tries the page again.
  func retry() {
    guard error != nil else { return }
    loadState = allImages.isEmpty ? .idle : .loaded
    if filter.isActive {
      Task { await loadAll() }
    } else {
      requestNextPage()
    }
  }

  /// Reloads from the first page, replacing the list once the Mac answers.
  func refresh() async {
    invalidateLoads()
    let generation = generation
    let limit = pageLimit
    isRefreshing = true
    loadState = .loading
    let task = Task { [loadPage] in
      let result = await capture { try await loadPage(nil, limit) }
      self.finishPage(result, generation: generation, replacing: true)
    }
    pageTask = task
    await task.value
    if filter.isActive, generation == self.generation { Task { await loadAll() } }
  }

  /// Shows only the images `filter` lets through, loading the whole project if it is on.
  func apply(_ filter: GalleryFilter) {
    guard filter.normalized != self.filter.normalized else { return }
    self.filter = filter
    invalidateLoads()
    if loadState == .loading, !isRefreshing { loadState = hasLoadedFirstPage ? .loaded : .idle }
    images = []
    indices = [:]
    include(allImages)
    visibleRange = nil
    prefetchedRange = nil
    focusedImage = nil
    cancelPrefetches()
    if isRefreshing {
      Task { await refresh() }
      return
    }
    guard error == nil else { return }
    if filter.isActive {
      Task { await loadAll() }
    } else if !hasLoadedFirstPage {
      requestNextPage()
    }
  }

  /// Stops loading, for a model that is no longer shown. A page on its way is dropped.
  func stopLoading() {
    invalidateLoads()
    isRefreshing = false
    if loadState == .loading { loadState = hasLoadedFirstPage ? .loaded : .idle }
  }

  /// Pages in until `image` is loaded, for a viewer opened on an image the grid hasn't reached. Gives up when a
  /// page brings neither images nor a new cursor, as after a failure that isn't a `GalleryError`.
  @discardableResult
  func ensureLoaded(_ image: ImageID) async -> Bool {
    while indices[image] == nil {
      guard canLoadMore, error == nil, !Task.isCancelled else { return false }
      let before = (count: allImages.count, cursor: nextCursor)
      await loadNextPage()
      if indices[image] == nil, allImages.count == before.count, nextCursor == before.cursor { return false }
    }
    return true
  }

  // MARK: - Ratings

  /// Shows a rating before the Mac has confirmed it. `RatingEditor` is the only caller.
  func setLocalRating(_ rating: Int, for image: ImageID) {
    if let index = allIndices[image], allImages[index].rating != rating { allImages[index].rating = rating }
    if let index = indices[image], images[index].rating != rating { images[index].rating = rating }
  }

  /// Takes the Mac's copy of an image that is already loaded.
  func replace(_ image: GalleryImage) {
    if let index = allIndices[image.id], allImages[index] != image { allImages[index] = image }
    if let index = indices[image.id], images[index] != image { images[index] = image }
  }

  func noteProjectGone() {
    isProjectGone = true
  }

  // MARK: - Scrolling

  /// Called as cells scroll into view: loads ahead and prefetches the next screens in the direction of travel.
  func noteVisible(_ ids: [ImageID]) {
    let positions = ids.compactMap { indices[$0] }
    guard let first = positions.min(), let last = positions.max() else { return }
    let movingUp = visibleRange.map { first < $0.lowerBound } ?? false
    visibleRange = first...last
    if last >= images.count - Self.loadAhead { requestNextPage() }
    prefetchAround(first...last, movingUp: movingUp)
  }

  /// Called as the viewer pages: keeps the grid in step and loads ahead before the viewer runs out of images.
  func noteViewing(_ image: ImageID) {
    focusedImage = image
    guard let position = indices[image] else { return }
    if position >= images.count - Self.viewerLoadAhead { requestNextPage() }
  }

  /// Drops queued prefetches once the grid is off screen. The next scroll prefetches again.
  func stopPrefetching() {
    prefetchedRange = nil
    cancelPrefetches()
  }

  /// Called with the cells that are at least mostly on screen.
  func noteMostlyVisible(_ ids: [ImageID]) {
    mostlyVisibleIDs = Set(ids)
  }

  func isMostlyVisible(_ image: ImageID) -> Bool {
    mostlyVisibleIDs.contains(image)
  }

  /// The first image on screen, used to keep the grid anchored when its column count changes.
  var firstVisibleImage: ImageID? {
    guard let index = visibleRange?.lowerBound, images.indices.contains(index) else { return nil }
    return images[index].id
  }

  // MARK: - Private

  private func requestNextPage() {
    guard pageTask == nil, canLoadMore, error == nil else { return }
    startPageLoad()
  }

  private var pageLimit: Int { filter.isActive ? Self.fullPageSize : Self.pageSize }

  /// Drops the page on its way and stops `loadAll`, so neither changes the list once it no longer applies.
  private func invalidateLoads() {
    pageTask?.cancel()
    pageTask = nil
    loadAllTask = nil
    generation += 1
  }

  /// Stops when a page brings nothing new or the Mac hands back a cursor already followed, so a cycle of cursors
  /// can't page forever.
  private func pageThroughAll(generation: Int) async {
    var followed: Set<String?> = []
    while generation == self.generation, canLoadMore, error == nil {
      let before = (count: allImages.count, cursor: nextCursor)
      guard followed.insert(nextCursor).inserted else { return }
      if pageTask == nil { startPageLoad() }
      await pageTask?.value
      if allImages.count == before.count, nextCursor == before.cursor { return }
    }
  }

  private func startPageLoad() {
    let cursor = nextCursor
    let generation = generation
    let limit = pageLimit
    loadState = .loading
    pageTask = Task { [loadPage] in
      let result = await capture { try await loadPage(cursor, limit) }
      self.finishPage(result, generation: generation, replacing: false)
    }
  }

  private func finishPage(_ result: Result<ImagePage, any Error>, generation: Int, replacing: Bool) {
    guard generation == self.generation else { return }
    pageTask = nil
    if replacing { isRefreshing = false }
    switch result {
    case .success(let page):
      if replacing {
        images = []
        indices = [:]
        allImages = []
        allIndices = [:]
        visibleRange = nil
        prefetchedRange = nil
      }
      append(page.images)
      total = page.total
      nextCursor = page.nextCursor
      hasLoadedFirstPage = true
      loadState = .loaded
    case .failure(let error as GalleryError):
      if error.isProjectGone { isProjectGone = true }
      loadState = .failed(error)
    case .failure:
      loadState = hasLoadedFirstPage ? .loaded : .idle
    }
  }

  private func append(_ page: [GalleryImage]) {
    var fresh: [GalleryImage] = []
    fresh.reserveCapacity(page.count)
    for var image in page where allIndices[image.id] == nil {
      allIndices[image.id] = allImages.count + fresh.count
      if let pending = ratings.pendingRating(for: image.id) { image.rating = pending }
      fresh.append(image)
    }
    allImages.append(contentsOf: fresh)
    include(fresh)
  }

  /// Adds the images among `candidates` that the filter lets through, counting ratings not yet saved.
  private func include(_ candidates: [GalleryImage]) {
    let passing =
      filter.isActive
      ? candidates.filter { filter.matches(rating: ratings.pendingRating(for: $0.id) ?? $0.rating, isVideo: $0.isVideo) }
      : candidates
    for (offset, image) in passing.enumerated() { indices[image.id] = images.count + offset }
    images.append(contentsOf: passing)
  }

  private func prefetchAround(_ visible: ClosedRange<Int>, movingUp: Bool) {
    guard let spec = thumbnailSpec else { return }
    let span = visible.count * (spec.size == .large ? Self.largePrefetchScreens : Self.prefetchScreens)
    let range =
      movingUp
      ? max(0, visible.lowerBound - span)..<visible.lowerBound
      : min(visible.upperBound + 1, images.count)..<min(visible.upperBound + 1 + span, images.count)
    guard range != prefetchedRange else { return }
    prefetchedRange = range
    guard !range.isEmpty else { return }
    let ids = images[range].map(\.id)
    prefetch(movingUp ? ids.reversed() : ids, spec)
  }
}

private nonisolated func capture<Value>(_ body: () async throws -> Value) async -> Result<Value, any Error> {
  do {
    return .success(try await body())
  } catch {
    return .failure(error)
  }
}

extension GridModel {
  /// Pages in until each of `ids` is shown, and returns those the whole list, once loaded, doesn't show. Returns none
  /// when loading stops before the end, since the rest may still hold them.
  func unshown(among ids: Set<ImageID>) async -> Set<ImageID> {
    for id in ids where index(of: id) == nil {
      await ensureLoaded(id)
    }
    guard !canLoadMore else { return [] }
    return ids.filter { index(of: $0) == nil }
  }
}
