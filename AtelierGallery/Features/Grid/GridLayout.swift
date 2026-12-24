import CoreGraphics
import Foundation

/// Column count and cell size for the grid at a given width.
nonisolated struct GridLayout: Hashable, Sendable {
  static let columnsKey = "grid.columns"
  static let columnRange = 2...6
  static let defaultColumns = 3
  static let spacing: CGFloat = 2
  /// The width the preferred column count is chosen for; wider screens get proportionally more columns.
  static let referenceWidth: CGFloat = 400
  static let maximumColumns = 12

  let columns: Int
  let cellSide: CGFloat

  init(width: CGFloat, preferredColumns: Int) {
    let preferred = min(max(preferredColumns, Self.columnRange.lowerBound), Self.columnRange.upperBound)
    let scaled = Int((max(width, 0) / Self.referenceWidth * CGFloat(preferred)).rounded())
    columns = max(preferred, min(scaled, Self.maximumColumns))
    cellSide = max(0, (width - Self.spacing * CGFloat(columns - 1)) / CGFloat(columns))
  }

  func thumbnailSpec(scale: CGFloat) -> GridThumbnailSpec {
    GridThumbnailSpec(cellPixels: Int((cellSide * scale).rounded(.up)))
  }

  /// The index of the cell under `point`, in the grid's own coordinates, of `count` cells; nil past the last cell.
  /// Spacing belongs to the cell before it, so a point in a gap still hits a cell. With `clamping`, a point past the
  /// last cell gives the last cell.
  func index(at point: CGPoint, count: Int, clamping: Bool = false) -> Int? {
    guard cellSide > 0, count > 0 else { return nil }
    let pitch = cellSide + Self.spacing
    let column = min(max(Int(point.x / pitch), 0), columns - 1)
    let row = max(Int((point.y / pitch).rounded(.down)), 0)
    let index = row * columns + column
    guard index < count else { return clamping ? count - 1 : nil }
    return point.y < 0 && !clamping ? nil : index
  }

  /// The preferred column count after one pinch step; pinching out (`zoomIn`) shows fewer, larger cells.
  static func step(_ preferred: Int, zoomIn: Bool) -> Int {
    let next = preferred + (zoomIn ? -1 : 1)
    return min(max(next, columnRange.lowerBound), columnRange.upperBound)
  }
}

/// Which server thumbnail a grid cell shows, and how large it is decoded.
nonisolated struct GridThumbnailSpec: Hashable, Sendable {
  let size: ThumbnailSize
  let maxPixel: Int

  /// `maxPixel` covers a 2:3 image filling the square cell, so portrait and landscape images stay sharp.
  init(cellPixels: Int) {
    size = ThumbnailKey.size(forPixels: cellPixels)
    maxPixel = PixelBucket.bucket(for: Int((Double(max(cellPixels, 1)) * 1.5).rounded(.up)))
  }
}
