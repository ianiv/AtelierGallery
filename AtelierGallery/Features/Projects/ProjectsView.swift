import SwiftUI

struct ProjectsView: View {
  @Environment(AppModel.self) private var app
  @State private var model: ProjectsModel
  @State private var retryCount = 0

  init(context: GalleryContext) {
    _model = State(initialValue: ProjectsModel(context: context))
  }

  var body: some View {
    @Bindable var bindable = app
    content
      .navigationTitle("Projects")
      .navigationSubtitle(app.connection.server?.name ?? "")
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button("Server", systemImage: "desktopcomputer") {
            app.isShowingServerSettings = true
          }
          .accessibilityIdentifier("projects.server")
        }
      }
      .safeAreaInset(edge: .bottom) {
        if let bannerError {
          StatusBanner(error: bannerError, isRetrying: isRetrying) { retryCount += 1 }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
      }
      .animation(.smooth, value: bannerError)
      .task(id: retryCount) {
        if retryCount > 0, app.connectionError != nil {
          async let verified: Void = app.verify()
          await model.load()
          await verified
        } else {
          await model.load()
        }
        app.openPendingRoute(in: model.projects)
      }
      .task(id: app.projectsReloadRequest) {
        guard app.projectsReloadRequest > 0 else { return }
        await model.refresh()
      }
      .overlay(alignment: .top) {
        if let notice = app.notice {
          NoticeBanner(message: notice) { app.notice = nil }
            .transition(.move(edge: .top).combined(with: .opacity))
        }
      }
      .animation(.smooth, value: app.notice)
      .sheet(isPresented: $bindable.isShowingServerSettings) {
        ServerSettingsView()
      }
  }

  @ViewBuilder
  private var content: some View {
    if model.projects.isEmpty {
      emptyState
    } else {
      List(model.projects) { project in
        NavigationLink(value: Route.project(project)) {
          ProjectRow(project: project, context: model.context)
        }
        .accessibilityIdentifier("projects.row.\(project.id.rawValue)")
      }
      .refreshable {
        async let verified: Void = app.connectionError == nil ? () : app.verify()
        await model.refresh()
        await verified
      }
      .scrollEdgeEffectStyle(.soft, for: .top)
    }
  }

  @ViewBuilder
  private var emptyState: some View {
    switch model.loadState {
    case .idle, .loading:
      ProgressView("Loading Projects…")
    case .failed(let listError):
      let error = app.connectionError ?? listError
      ContentUnavailableView {
        Label(error.title, systemImage: error.symbolName)
      } description: {
        Text("\(error.explanation)\n\n\(error.recovery)")
      } actions: {
        Button("Try Again") { retryCount += 1 }
          .buttonStyle(.glassProminent)
          .accessibilityIdentifier("projects.retry")
      }
    case .loaded:
      ContentUnavailableView(
        "No Projects",
        systemImage: "square.stack",
        description: Text("Projects you make in Atelier appear here.")
      )
      .refreshable { await model.refresh() }
    }
  }

  /// Shown only over a list; with nothing on screen, the empty state explains the problem instead.
  private var bannerError: GalleryError? {
    guard !model.projects.isEmpty else { return nil }
    return app.connectionError ?? model.error
  }

  private var isRetrying: Bool {
    model.loadState == .loading || app.phase == .verifying
  }
}
