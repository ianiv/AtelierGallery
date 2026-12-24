import CoreGraphics
import Testing

@testable import AtelierGallery

@Suite struct SelectionDragTests {
  /// Three 132 pt columns with 2 pt gaps.
  private let layout = GridLayout(width: 400, preferredColumns: 3)

  @Test func findsTheCellUnderAPoint() {
    #expect(layout.columns == 3)
    #expect(layout.index(at: CGPoint(x: 10, y: 10), count: 30) == 0)
    #expect(layout.index(at: CGPoint(x: 140, y: 10), count: 30) == 1)
    #expect(layout.index(at: CGPoint(x: 399, y: 10), count: 30) == 2)
    #expect(layout.index(at: CGPoint(x: 10, y: 135), count: 30) == 3)
    #expect(layout.index(at: CGPoint(x: 270, y: 134 * 4 + 1), count: 30) == 14)
  }

  @Test func aPointInAGapHitsTheCellBeforeIt() {
    #expect(layout.index(at: CGPoint(x: 133, y: 10), count: 30) == 0)
    #expect(layout.index(at: CGPoint(x: 10, y: 133), count: 30) == 0)
  }

  @Test func pastTheLastCellHitsNothingUnlessClamped() {
    #expect(layout.index(at: CGPoint(x: 270, y: 134 * 2), count: 7) == nil)
    #expect(layout.index(at: CGPoint(x: 270, y: 134 * 2), count: 7, clamping: true) == 6)
    #expect(layout.index(at: CGPoint(x: 10, y: -5), count: 7) == nil)
    #expect(layout.index(at: CGPoint(x: 10, y: -5), count: 7, clamping: true) == 0)
    #expect(layout.index(at: CGPoint(x: 10, y: 10), count: 0) == nil)
  }

  @Test func usesTheLiveColumnCount() {
    let wide = GridLayout(width: 1000, preferredColumns: 3)
    #expect(wide.columns == 8)
    #expect(wide.index(at: CGPoint(x: 999, y: 10), count: 100) == 7)
  }

  @Test func selectsOnlyWhenTheDragStartsSideways() {
    #expect(SelectionDrag.isHorizontalStart(CGPoint(x: 300, y: 100)))
    #expect(SelectionDrag.isHorizontalStart(CGPoint(x: -300, y: 50)))
    #expect(!SelectionDrag.isHorizontalStart(CGPoint(x: 100, y: 300)))
    #expect(!SelectionDrag.isHorizontalStart(CGPoint(x: 0, y: -40)))
  }

  @Test func scrollsFasterCloserToAnEdge() {
    let visible: ClosedRange<CGFloat> = 1000...1600
    #expect(SelectionDrag.autoScrollStep(at: 1300, visible: visible) == 0)
    #expect(SelectionDrag.autoScrollStep(at: 1030, visible: visible) == -SelectionDrag.maxSpeed / 2)
    #expect(SelectionDrag.autoScrollStep(at: 990, visible: visible) == -SelectionDrag.maxSpeed)
    #expect(SelectionDrag.autoScrollStep(at: 1570, visible: visible) == SelectionDrag.maxSpeed / 2)
  }
}
