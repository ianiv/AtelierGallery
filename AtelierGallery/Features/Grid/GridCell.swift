import SwiftUI

/// One grid cell: opens the viewer, or in selection mode selects. The cell keeps the same identity in both modes, so
/// the zoom transition and context menu survive switching. It reads the selection itself, so a change redraws only the
/// cells on screen, not the grid.
struct GridCell: View {
  let image: GalleryImage
  let project: ProjectID
  let context: GalleryContext
  let spec: GridThumbnailSpec
  let isCompact: Bool
  let selection: GridSelection
  let ratings: RatingEditor
  let canRate: Bool
  let zoomNamespace: Namespace.ID
  /// The grid's images in order, for selecting a range.
  let order: () -> [ImageID]
  let open: () -> Void

  var body: some View {
    let isSelecting = selection.isSelecting
    let isSelected = selection.isSelected(image.id)
    Button {
      if isSelecting { selection.toggle(image.id) } else { open() }
    } label: {
      ThumbnailCell(
        image: image,
        pipeline: context.thumbnails,
        key: context.thumbnailKey(image.id, in: project, size: spec.size),
        maxPixel: spec.maxPixel,
        isSelecting: isSelecting,
        isSelected: isSelected
      )
    }
    .buttonStyle(.plain)
    .hoverEffect(.highlight)
    .accessibilityActions {
      if isSelecting, selection.lastToggled != nil, selection.lastToggled != image.id {
        Button("Select Range from Last") { selection.selectRange(to: image.id, in: order()) }
      }
      if canRate {
        ForEach(0...5, id: \.self) { rating in
          Button(rating == 0 ? "Clear Rating" : "Rate \(RatingText.spoken(rating))") {
            ratings.set(rating, for: image.id)
          }
        }
      }
    }
    .accessibilityIdentifier("grid.cell.\(image.id.rawValue)")
    .overlay {
      ThumbnailBadges(image: image, isCompact: isCompact)
    }
    .overlay {
      if isSelecting { SelectionMark(isSelected: isSelected) }
    }
    .matchedTransitionSource(id: image.id, in: zoomNamespace)
    .contextMenu {
      if canRate { ratingPicker }
    }
  }

  private var ratingPicker: some View {
    Picker(
      "Rating",
      selection: Binding(get: { image.rating }, set: { ratings.set($0, for: image.id) })
    ) {
      ForEach(0...5, id: \.self) { rating in
        Text(RatingText.stars(rating))
          .accessibilityLabel(RatingText.spoken(rating))
          .tag(rating)
      }
    }
    .pickerStyle(.inline)
    .accessibilityIdentifier("grid.ratingPicker")
  }
}
