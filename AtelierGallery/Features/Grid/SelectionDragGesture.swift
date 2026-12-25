import SwiftUI
import UIKit

/// A pan across the grid that selects, as in Photos. It begins only when the finger first moves mostly sideways, so a
/// vertical drag still scrolls, and the scroll view waits for it to fail before scrolling.
///
/// Reports points in the coordinates of the view it is attached to; attached to the grid, those are content
/// coordinates. The start point is where the finger went down, not where the pan was recognized.
struct SelectionDragGesture: UIGestureRecognizerRepresentable {
  var isEnabled: Bool
  var began: (CGPoint) -> Void
  var changed: (CGPoint) -> Void
  var ended: () -> Void

  func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
    Coordinator()
  }

  func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
    let pan = UIPanGestureRecognizer()
    pan.maximumNumberOfTouches = 1
    pan.delegate = context.coordinator
    pan.isEnabled = isEnabled
    return pan
  }

  func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
    recognizer.isEnabled = isEnabled
  }

  func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
    let point = context.converter.localLocation
    switch recognizer.state {
    case .began:
      let moved = recognizer.translation(in: recognizer.view)
      began(CGPoint(x: point.x - moved.x, y: point.y - moved.y))
      changed(point)
    case .changed:
      changed(point)
    case .ended, .cancelled, .failed:
      ended()
    default:
      break
    }
  }

  final class Coordinator: NSObject, UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
      guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
      return SelectionDrag.isHorizontalStart(pan.velocity(in: pan.view))
    }

    func gestureRecognizer(
      _ recognizer: UIGestureRecognizer,
      shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool {
      other is UIPanGestureRecognizer && other.view is UIScrollView
    }
  }
}

/// Drives a selecting drag: the cell under the finger, the range from the anchor over the selection as it was before
/// the drag, and scrolling while the finger rests near the top or bottom edge.
///
/// Not observable: the scroll geometry it keeps changes every frame and must not redraw the grid.
final class SelectionDrag {
  /// How close to the top or bottom of the visible grid the finger scrolls it.
  static let edge: CGFloat = 60
  /// Points scrolled per frame with the finger at the very edge.
  static let maxSpeed: CGFloat = 18

  var geometry: ScrollGeometry?

  private var selection: GridSelection?
  private var layout = GridLayout(width: 0, preferredColumns: GridLayout.defaultColumns)
  private var order: [ImageID] = []
  private var base: Set<ImageID> = []
  private var mode = GridSelection.DragMode.select
  private var anchor: Int?
  private var point = CGPoint.zero
  private var offsetAtPoint: CGFloat = 0
  private var hasHitLimit = false
  private var scroll: (CGFloat) -> Void = { _ in }
  private var autoScroll: Task<Void, Never>?

  /// A pan selects only if it starts mostly sideways.
  static func isHorizontalStart(_ velocity: CGPoint) -> Bool {
    abs(velocity.x) > abs(velocity.y)
  }

  /// How far to scroll per frame for a finger at `y`, in content coordinates, given the visible span: negative near
  /// the top, positive near the bottom, faster closer to the edge.
  static func autoScrollStep(at y: CGFloat, visible: ClosedRange<CGFloat>) -> CGFloat {
    if y < visible.lowerBound + edge {
      let depth = min((visible.lowerBound + edge - y) / edge, 1)
      return -maxSpeed * depth
    }
    if y > visible.upperBound - edge {
      let depth = min((y - (visible.upperBound - edge)) / edge, 1)
      return maxSpeed * depth
    }
    return 0
  }

  func begin(
    at start: CGPoint,
    layout: GridLayout,
    order: [ImageID],
    selection: GridSelection,
    scroll: @escaping (CGFloat) -> Void
  ) {
    guard let anchor = layout.index(at: start, count: order.count) else { return }
    self.selection = selection
    self.layout = layout
    self.order = order
    self.anchor = anchor
    self.scroll = scroll
    base = selection.selected
    mode = selection.isSelected(order[anchor]) ? .deselect : .select
    hasHitLimit = false
    point = start
    offsetAtPoint = geometry?.contentOffset.y ?? 0
  }

  func move(to point: CGPoint) {
    guard anchor != nil else { return }
    self.point = point
    offsetAtPoint = geometry?.contentOffset.y ?? 0
    apply(at: point)
    updateAutoScroll()
  }

  func end() {
    autoScroll?.cancel()
    autoScroll = nil
    anchor = nil
    selection = nil
    order = []
  }

  private func apply(at point: CGPoint) {
    guard let anchor, let selection, let current = layout.index(at: point, count: order.count, clamping: true) else { return }
    let hitLimit = selection.applyRange(from: anchor, to: current, in: order, base: base, mode: mode)
    if hitLimit, !hasHitLimit { selection.noteLimit() }
    hasHitLimit = hasHitLimit || hitLimit
  }

  /// The finger's point in content coordinates now, having scrolled since it last moved.
  private var currentPoint: CGPoint {
    let offset = geometry?.contentOffset.y ?? offsetAtPoint
    return CGPoint(x: point.x, y: point.y + offset - offsetAtPoint)
  }

  private var visibleSpan: ClosedRange<CGFloat>? {
    guard let geometry else { return nil }
    let top = geometry.contentOffset.y + geometry.contentInsets.top
    let bottom = geometry.contentOffset.y + geometry.containerSize.height - geometry.contentInsets.bottom
    return top < bottom ? top...bottom : nil
  }

  private func updateAutoScroll() {
    guard let visible = visibleSpan, Self.autoScrollStep(at: currentPoint.y, visible: visible) != 0 else {
      autoScroll?.cancel()
      autoScroll = nil
      return
    }
    guard autoScroll == nil else { return }
    autoScroll = Task { [weak self] in
      while !Task.isCancelled {
        guard let self, !self.tick() else { break }
        try? await Task.sleep(for: .milliseconds(16))
      }
      if !Task.isCancelled { self?.autoScroll = nil }
    }
  }

  /// Scrolls one frame's worth and extends the range to the finger. Returns true when there is nothing to scroll.
  private func tick() -> Bool {
    guard anchor != nil, let geometry, let visible = visibleSpan else { return true }
    let step = Self.autoScrollStep(at: currentPoint.y, visible: visible)
    let minOffset = -geometry.contentInsets.top
    let maxOffset = max(geometry.contentSize.height - geometry.containerSize.height + geometry.contentInsets.bottom, minOffset)
    let target = min(max(geometry.contentOffset.y + step, minOffset), maxOffset)
    guard step != 0, target != geometry.contentOffset.y else { return true }
    scroll(target + geometry.contentInsets.top)
    apply(at: currentPoint)
    return false
  }
}
