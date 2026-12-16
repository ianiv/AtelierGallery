import SwiftUI

/// The grid's filter menu. It stays open as choices are made, so a kind and several ratings can be picked at once,
/// except that the system closes it when the filter turns on or off, because its label changes.
struct GridFilterMenu: View {
  @Binding var filter: GalleryFilter

  var body: some View {
    Menu {
      Section("Show") {
        Picker("Show", selection: $filter.kind) {
          Text("Images and Videos").tag(GalleryFilter.Kind.all)
          Text("Images").tag(GalleryFilter.Kind.images)
          Text("Videos").tag(GalleryFilter.Kind.videos)
        }
        .pickerStyle(.inline)
        .labelsHidden()
        .accessibilityIdentifier("grid.filter.kind")
      }

      Section("Rating") {
        ForEach(0...5, id: \.self) { rating in
          Toggle(isOn: selection(of: rating)) {
            Text(rating == 0 ? "Unrated" : String(repeating: "★", count: rating))
              .accessibilityLabel(rating == 0 ? "Unrated" : RatingText.spoken(rating))
          }
          .accessibilityIdentifier("grid.filter.rating.\(rating)")
        }
      }

      Section {
        Button("Show All", systemImage: "xmark.circle") { filter = GalleryFilter() }
          .disabled(!filter.isActive)
          .accessibilityIdentifier("grid.filter.clear")
      }
    } label: {
      Label(
        "Filter",
        systemImage: filter.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle"
      )
    }
    .tint(filter.isActive ? Color.accentColor : nil)
    .menuActionDismissBehavior(.disabled)
    .accessibilityLabel("Filter")
    .accessibilityValue(filter.isActive ? filter.spokenSummary : "Off")
    .accessibilityIdentifier("grid.filter")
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
