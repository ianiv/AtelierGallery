import Observation

/// The grid's selection mode: which items will be shared together, at most `limit` of them.
@Observable
final class GridSelection {
  static let limit = 5

  enum Toggle: Equatable {
    case selected
    case deselected
    /// The item wasn't selected because `limit` already are.
    case atLimit
  }

  enum DragMode: Equatable {
    case select
    case deselect
  }

  private(set) var isSelecting = false
  private(set) var selected: Set<ImageID> = []
  /// Where a Shift-click or "Select Range from Last" starts.
  private(set) var lastToggled: ImageID?
  /// Goes up each time a choice is refused at the limit, to trigger the haptic and the hint.
  private(set) var limitHintCount = 0

  var count: Int { selected.count }
  var isFull: Bool { selected.count >= Self.limit }

  func isSelected(_ id: ImageID) -> Bool { selected.contains(id) }

  func begin() {
    isSelecting = true
  }

  func end() {
    isSelecting = false
    selected = []
    lastToggled = nil
  }

  @discardableResult
  func toggle(_ id: ImageID) -> Toggle {
    if selected.contains(id) {
      selected.remove(id)
      lastToggled = id
      return .deselected
    }
    guard !isFull else {
      noteLimit()
      return .atLimit
    }
    selected.insert(id)
    lastToggled = id
    return .selected
  }

  func deselectAll() {
    selected = []
    lastToggled = nil
  }

  /// Keeps only the selected items `isShown` lets through, as when a filter hides some.
  func prune(keeping isShown: (ImageID) -> Bool) {
    let kept = selected.filter(isShown)
    if kept.count != selected.count { selected = kept }
    if let last = lastToggled, !isShown(last) { lastToggled = nil }
  }

  func noteLimit() {
    limitHintCount += 1
  }

  /// Applies a drag from `anchor` to `current`, indices into `order`, over the selection as it was before the drag.
  /// Selecting fills from the anchor towards `current` and stops at `limit`; deselecting clears the whole range.
  /// Returns whether the limit stopped it.
  @discardableResult
  func applyRange(from anchor: Int, to current: Int, in order: [ImageID], base: Set<ImageID>, mode: DragMode) -> Bool {
    let (range, hitLimit) = Self.range(from: anchor, to: current, in: order, base: base, mode: mode)
    if range != selected { selected = range }
    return hitLimit
  }

  /// Selects from the last toggled item to `id`, in grid order, up to `limit`. Returns whether the limit stopped it.
  @discardableResult
  func selectRange(to id: ImageID, in order: [ImageID]) -> Bool {
    guard let target = order.firstIndex(of: id) else { return false }
    let anchor = lastToggled.flatMap { order.firstIndex(of: $0) } ?? target
    let hitLimit = applyRange(from: anchor, to: target, in: order, base: selected, mode: .select)
    lastToggled = id
    if hitLimit { noteLimit() }
    return hitLimit
  }

  static func range(
    from anchor: Int,
    to current: Int,
    in order: [ImageID],
    base: Set<ImageID>,
    mode: DragMode
  ) -> (Set<ImageID>, hitLimit: Bool) {
    guard order.indices.contains(anchor), order.indices.contains(current) else { return (base, false) }
    let step = current >= anchor ? 1 : -1
    var result = base
    for index in stride(from: anchor, through: current, by: step) {
      let id = order[index]
      switch mode {
      case .deselect:
        result.remove(id)
      case .select:
        guard !result.contains(id) else { continue }
        guard result.count < limit else { return (result, true) }
        result.insert(id)
      }
    }
    return (result, false)
  }

  /// "Select Items", "1 Image Selected", "2 Videos Selected" or "3 Items Selected".
  static func title(images: Int, videos: Int) -> String {
    switch (images, videos) {
    case (0, 0): "Select Items"
    case (_, 0): images == 1 ? "1 Image Selected" : "\(images) Images Selected"
    case (0, _): videos == 1 ? "1 Video Selected" : "\(videos) Videos Selected"
    default: "\(images + videos) Items Selected"
    }
  }
}
