import SwiftUI

/// The grid's filter menu. It stays open as choices are made, so a kind and several ratings can be picked at once.
///
/// Its rows become system menu items, which carry no accessibility identifiers, so UI tests find them by label.
struct GridFilterMenu: View {
  @Binding var filter: GalleryFilter

  var body: some View {
    Menu {
      Section("Show") {
        kindToggle("Images and Videos", .all)
        kindToggle("Images", .images)
        kindToggle("Videos", .videos)
      }

      Section("Rating") {
        ForEach(0...5, id: \.self) { rating in
          Toggle(isOn: selection(of: rating)) {
            Text(rating == 0 ? "Unrated" : String(repeating: "★", count: rating))
              .accessibilityLabel(rating == 0 ? "Unrated" : RatingText.spoken(rating))
          }
        }
      }

      Section {
        Button("Show All", systemImage: "xmark.circle") { filter = GalleryFilter() }
      }
    } label: {
      // The system closes a toolbar menu whose label changes, so the label stays the same whatever the filter.
      Label("Filter", systemImage: "line.3.horizontal.decrease.circle")
    }
    .menuActionDismissBehavior(.disabled)
    .accessibilityLabel(filter.isActive ? "Filter, \(filter.spokenSummary)" : "Filter")
    .accessibilityIdentifier("grid.filter")
  }

  /// A row of the Show section. Toggles rather than an inline picker, because the menu leaves out a picker's title.
  private func kindToggle(_ title: String, _ kind: GalleryFilter.Kind) -> some View {
    Toggle(title, isOn: Binding(get: { filter.kind == kind }, set: { if $0 { filter.kind = kind } }))
  }

  private func selection(of rating: Int) -> Binding<Bool> {
    Binding(
      get: { filter.ratings.contains(rating) },
      set: { isOn in
        if isOn != filter.ratings.contains(rating) { filter.toggle(rating) }
      }
    )
  }
}
