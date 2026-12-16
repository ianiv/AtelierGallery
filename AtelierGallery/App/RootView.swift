import Observation
import SwiftUI

@Observable
final class RootModel {
  var title = "Atelier Gallery"
}

struct RootView: View {
  @State private var model = RootModel()

  var body: some View {
    NavigationStack {
      ContentUnavailableView(model.title, systemImage: "photo.on.rectangle.angled")
        .navigationTitle(model.title)
    }
  }
}

#Preview {
  RootView()
}
