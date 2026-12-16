import CoreGraphics
import Testing

@testable import AtelierGallery

struct GridLayoutTests {
  @Test func phoneWidthUsesThePreferredColumns() {
    let layout = GridLayout(width: 402, preferredColumns: 3)
    #expect(layout.columns == 3)
    #expect(abs(layout.cellSide - (402 - 4) / 3) < 0.001)
  }

  @Test func widerScreensGetMoreColumns() {
    #expect(GridLayout(width: 1024, preferredColumns: 3).columns == 8)
    #expect(GridLayout(width: 1376, preferredColumns: 6).columns == GridLayout.maximumColumns)
  }

  @Test func preferredColumnsAreClamped() {
    #expect(GridLayout(width: 402, preferredColumns: 9).columns == 6)
    #expect(GridLayout(width: 402, preferredColumns: 0).columns == 2)
  }

  @Test func pinchStepsStayInRange() {
    #expect(GridLayout.step(3, zoomIn: true) == 2)
    #expect(GridLayout.step(2, zoomIn: true) == 2)
    #expect(GridLayout.step(6, zoomIn: false) == 6)
  }

  @Test func smallThumbnailsForSmallCells() {
    let spec = GridLayout(width: 402, preferredColumns: 3).thumbnailSpec(scale: 3)
    #expect(spec.size == .small)
    #expect(spec.maxPixel == 768)
    #expect(GridLayout(width: 402, preferredColumns: 2).thumbnailSpec(scale: 3).size == .large)
    #expect(GridLayout(width: 440, preferredColumns: 3).thumbnailSpec(scale: 3).size == .small)
    #expect(GridThumbnailSpec(cellPixels: 440).size == ThumbnailKey.size(forPixels: 440))
    #expect(GridThumbnailSpec(cellPixels: 441).size == ThumbnailKey.size(forPixels: 441))
  }
}
