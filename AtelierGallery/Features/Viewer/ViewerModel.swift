import CoreGraphics
import Foundation
import Observation

@Observable
final class ViewerModel {
  enum StartState: Equatable {
    case resolving
    case ready
    case missing(GalleryError?)
  }

  let grid: GridModel
  let start: ImageID
  var currentID: ImageID?
  var isChromeHidden = false
  var isShowingInfo = false
  private(set) var isZoomed = false
  private(set) var startState: StartState
  /// Bumped by `retryStart()`; the view runs `resolveStart()` once per value.
  private(set) var startAttempt = 0

  init(grid: GridModel, start: ImageID) {
    self.grid = grid
    self.start = start
    let loaded = grid.index(of: start) != nil
    startState = loaded ? .ready : .resolving
    currentID = loaded ? start : nil
  }

  var current: GalleryImage? {
    currentID.flatMap(grid.image(withID:))
  }

  /// A failure to load more images once the viewer is showing some. A project that went away is left to the grid,
  /// which returns to the project list.
  var pageError: GalleryError? {
    guard startState == .ready, !grid.isProjectGone else { return nil }
    return grid.error
  }

  /// "12 of 3,000", using the Mac's total rather than how many images have loaded so far. Under a filter, the total
  /// is how many images pass it.
  var positionText: String {
    guard let currentID, let index = grid.index(of: currentID) else { return "" }
    let count = grid.images.count
    let total = grid.filter.isActive ? count : max(grid.total ?? count, count)
    return "\((index + 1).formatted()) of \(total.formatted())"
  }

  /// Pages the grid in until the start image is loaded, for a viewer opened on an image the grid hasn't reached.
  func resolveStart() async {
    guard startState == .resolving else { return }
    await grid.loadFirstPage()
    if await grid.ensureLoaded(start) {
      currentID = start
      startState = .ready
    } else if !Task.isCancelled {
      startState = .missing(grid.error)
    }
  }

  /// A start that failed with an error, or before the grid reached the end of the project, may load if tried again.
  var canRetryStart: Bool {
    guard case .missing(let error) = startState else { return false }
    return error != nil || grid.canLoadMore
  }

  func retryStart() {
    guard case .missing = startState else { return }
    grid.retry()
    startState = .resolving
    startAttempt += 1
  }

  func currentChanged() {
    isZoomed = false
    guard let currentID else { return }
    grid.noteViewing(currentID)
  }

  func zoomChanged(isZoomed: Bool) {
    if self.isZoomed != isZoomed { self.isZoomed = isZoomed }
  }
}

nonisolated enum ViewerSizing {
  /// A 3072 px square decodes to 36 MB; the next bucket up would be 64 MB for every live page.
  static let maxPixelCap = 3072

  /// About three times the screen's points on its longer side, so it stays sharp when zoomed, up to `maxPixelCap`.
  static func maxPixel(for size: CGSize) -> Int {
    min(PixelBucket.bucket(for: Int((max(size.width, size.height) * 3).rounded(.up))), maxPixelCap)
  }
}
