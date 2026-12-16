import SwiftUI

struct RootView: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    @Bindable var bindable = model
    Group {
      if let context = model.context {
        NavigationStack(path: $bindable.path) {
          ProjectsView(context: context)
            .navigationDestination(for: Route.self) { route in
              destination(for: route, context: context)
            }
        }
        .id(ObjectIdentifier(context))
        .task(id: ObjectIdentifier(context)) {
          async let verified: Void = model.verify()
          await context.thumbnails.trimDiskCache()
          await verified
        }
        .sheet(isPresented: $bindable.isShowingConnect) {
          NavigationStack {
            ConnectView(mode: .repair)
          }
        }
      } else {
        NavigationStack {
          ConnectView(mode: .initial)
        }
      }
    }
    .environment(\.galleryContext, model.context)
    .sheet(item: $bindable.pendingPairing) { link in
      PairingConfirmationView(link: link)
    }
    .alert(
      model.linkError?.title ?? "",
      isPresented: Binding(get: { model.linkError != nil }, set: { if !$0 { model.linkError = nil } }),
      presenting: model.linkError
    ) { _ in
      Button("OK") {}
    } message: { error in
      Text(error.message)
    }
  }

  @ViewBuilder
  private func destination(for route: Route, context: GalleryContext) -> some View {
    switch route {
    case .project(let project):
      ProjectPlaceholderView(project: project, context: context)
    case .viewer(_, let image):
      ContentUnavailableView("Image \(image.rawValue)", systemImage: "photo")
    }
  }
}
