import SwiftUI

struct RootView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.scenePhase) private var scenePhase
  @Namespace private var zoomNamespace
  @State private var grids = GridModels()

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
        .environment(\.originalUpgrader, Self.originalUpgrader(for: context))
        .onChange(of: model.path) { _, path in
          grids.keep(only: Set(path.map(\.projectID)))
        }
        .onChange(of: scenePhase, initial: true) { grids.isSceneActive = scenePhase == .active }
        .task(id: ObjectIdentifier(context)) {
          async let verified: Void = model.verifyIfNeeded()
          async let purged: Void = model.connection.purgeStaleCaches()
          await Self.trimCaches(of: context)
          _ = await (verified, purged)
        }
        .task(id: scenePhase) {
          guard scenePhase == .background else { return }
          await Self.trimCaches(of: context)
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
        .task { await model.connection.purgeStaleCaches() }
      }
    }
    .statusBarHidden(model.hidesStatusBar)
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

  private static func trimCaches(of context: GalleryContext) async {
    async let thumbnails: Void = context.thumbnails.trimDiskCache()
    async let originals: Void = context.originals.trimCache()
    async let videos: Void = context.videos.trimCache()
    _ = await (thumbnails, originals, videos)
  }

  private static func originalUpgrader(for context: GalleryContext) -> any OriginalUpgrader {
    #if DEBUG
    if let demo = LaunchOptions.current.demoOriginalUpgrader { return demo }
    #endif
    return StoreOriginalUpgrader(store: context.originals)
  }

  @ViewBuilder
  private func destination(for route: Route, context: GalleryContext) -> some View {
    switch route {
    case .project(let project):
      GridView(
        project: project,
        context: context,
        model: grids.model(for: project.id, context: context, filter: { model.gridFilter }),
        zoomNamespace: zoomNamespace
      )
    case .viewer(let project, let image):
      ViewerView(
        grid: grids.model(for: project, context: context, filter: { model.gridFilter }),
        start: image,
        context: context,
        zoomNamespace: zoomNamespace
      )
    }
  }
}
