import SwiftUI

struct GridView: View {
  let project: ProjectSummary
  let context: GalleryContext
  let model: GridModel
  let zoomNamespace: Namespace.ID

  @Environment(AppModel.self) var app
  @Environment(\.displayScale) private var displayScale
  @Environment(\.scenePhase) private var scenePhase
  @AppStorage(GridLayout.columnsKey) private var preferredColumns = GridLayout.defaultColumns
  @AppStorage(ShareSettings.removesMetadataKey) var removesMetadata = ShareSettings.removesMetadataDefault
  @State private var width: CGFloat = 0
  @State var position = ScrollPosition(idType: ImageID.self)
  @State private var pinchBaseline: CGFloat = 1
  @State private var selectionBox = LazyBox<GridSelection>()
  @State private var batchBox = LazyBox<BatchShareModel>()
  @State var drag = SelectionDrag()
  @State var showsLimitHint = false
  @State var escapeOwner = UUID()

  static let limitMessage = "You can share up to \(GridSelection.limit) items at a time"

  var selection: GridSelection {
    selectionBox { GridSelection() }
  }

  var batch: BatchShareModel {
    batchBox { BatchShareModel(context: context) }
  }

  var body: some View {
    let layout = GridLayout(width: width, preferredColumns: preferredColumns)
    content(layout)
      .navigationTitle(selection.isSelecting ? selectionTitle : project.name)
      .navigationSubtitle(selection.isSelecting ? selectionSubtitle : subtitle)
      .navigationBarTitleDisplayMode(.inline)
      .navigationBarBackButtonHidden(selection.isSelecting)
      .toolbar { toolbar }
      .toolbar(selection.isSelecting ? .visible : .hidden, for: .bottomBar)
      .overlay(alignment: .bottom) { limitHint }
      .onChange(of: escapeEndsSelection) { claimEscape() }
      .onAppear { claimEscape() }
      .sensoryFeedback(.warning, trigger: selection.limitHintCount)
      .task(id: selection.limitHintCount) { await showLimitHint() }
      .sheet(
        isPresented: Binding(get: { batch.isShowingModal }, set: { _ in }),
        onDismiss: { batch.modalDidDismiss() },
        content: { BatchShareProgressView(batch: batch) }
      )
      .onChange(of: scenePhase, initial: true) { batch.isSceneActive = scenePhase == .active }
      .onChange(of: model.images.isEmpty) { _, isEmpty in
        if isEmpty { selection.end() }
      }
      .safeAreaInset(edge: .bottom) {
        if let bannerError {
          StatusBanner(error: bannerError, isRetrying: model.isLoadingPage) { model.retry() }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if let failure = model.ratings.failure {
          StatusBanner(ratingFailure: failure, retry: { model.ratings.retry() }, dismiss: { model.ratings.dismissFailure() })
            .accessibilityIdentifier("rating.error")
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
      }
      .animation(.smooth, value: bannerError)
      .animation(.smooth, value: model.ratings.failure)
      .sensoryFeedback(.error, trigger: model.ratings.failureCount) { _, _ in isOnTop }
      .task { await model.loadFirstPage() }
      .onDisappear {
        EscapeCommand.release(owner: escapeOwner)
        model.stopPrefetching()
        batch.cancel()
        if batch.isIdle { selection.end() }
      }
      .onChange(of: layout.thumbnailSpec(scale: displayScale), initial: true) { _, spec in
        model.thumbnailSpec = spec
      }
      .onChange(of: layout.columns) {
        guard let anchor = model.firstVisibleImage else { return }
        position.scrollTo(id: anchor, anchor: .top)
      }
      .onChange(of: model.focusedImage) { _, image in
        guard let image, !model.isMostlyVisible(image) else { return }
        position.scrollTo(id: image, anchor: .center)
      }
      .onChange(of: app.gridFilter, initial: true) { _, filter in
        model.apply(filter)
        pruneSelection()
      }
      .onChange(of: model.isProjectGone) { _, gone in
        if gone { app.projectWentAway(named: project.name) }
      }
  }

  @ViewBuilder
  private func content(_ layout: GridLayout) -> some View {
    if model.images.isEmpty {
      emptyState
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
    } else {
      grid(layout)
    }
  }

  private func grid(_ layout: GridLayout) -> some View {
    ScrollView {
      if layout.cellSide > 0 {
        let spec = layout.thumbnailSpec(scale: displayScale)
        LazyVGrid(
          columns: Array(repeating: GridItem(.flexible(), spacing: GridLayout.spacing), count: layout.columns),
          spacing: GridLayout.spacing
        ) {
          ForEach(model.images) { image in
            GridCell(
              image: image,
              project: model.project,
              context: context,
              spec: spec,
              isCompact: layout.cellSide < ThumbnailCell.compactSide,
              selection: selection,
              ratings: model.ratings,
              canRate: canRate,
              zoomNamespace: zoomNamespace,
              order: { model.images.map(\.id) },
              open: { app.path.append(.viewer(model.project, start: image.id)) }
            )
          }
        }
        .scrollTargetLayout()
        .gesture(selectionDrag(layout))
        footer
      }
    }
    .scrollPosition($position)
    .onScrollGeometryChange(for: ScrollGeometry.self, of: { $0 }) { _, geometry in drag.geometry = geometry }
    .onScrollTargetVisibilityChange(idType: ImageID.self, threshold: 0.1) { model.noteVisible($0) }
    .onScrollTargetVisibilityChange(idType: ImageID.self, threshold: 0.9) { model.noteMostlyVisible($0) }
    .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
    .scrollEdgeEffectStyle(.soft, for: .top)
    .simultaneousGesture(pinch)
    .refreshable {
      await model.refresh()
      await reconcileSelection()
    }
    .accessibilityIdentifier("grid.scroll")
  }

  private var canRate: Bool { app.serverInfo?.supportsRating == true }

  /// Whether nothing is pushed over this grid. A viewer pushed over it plays the rating haptics instead.
  private var isOnTop: Bool {
    guard case .project(let top) = app.path.last else { return false }
    return top.id == model.project
  }

  @ViewBuilder
  private var footer: some View {
    if model.canLoadMore, model.error == nil {
      ProgressView()
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    } else if !model.canLoadMore, let total = model.total {
      Text(model.filter.isActive ? "\(Self.filteredCount(model.images.count, of: total)) images" : Self.count(total))
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }
  }

  @ViewBuilder
  private var emptyState: some View {
    switch model.loadState {
    case .idle, .loading:
      ProgressView("Loading Images…")
    case .loaded where model.filter.isActive && model.canLoadMore:
      ProgressView("Loading Images…")
    case .loaded where model.filter.isActive:
      ContentUnavailableView {
        Label("No \(Self.wrappable(model.filter.summary))", systemImage: "line.3.horizontal.decrease.circle")
          .accessibilityLabel("Nothing matches \(model.filter.spokenSummary)")
      } description: {
        Text("Nothing in this project matches the filter.")
      } actions: {
        Button("Show All") { app.gridFilter = GalleryFilter() }
          .buttonStyle(.glassProminent)
          .accessibilityIdentifier("grid.filter.clear")
      }
    case .failed(let error):
      ContentUnavailableView {
        Label(error.title, systemImage: error.symbolName)
      } description: {
        Text("\(error.explanation)\n\n\(error.recovery)")
      } actions: {
        Button("Try Again") { model.retry() }
          .buttonStyle(.glassProminent)
          .accessibilityIdentifier("grid.retry")
      }
    case .loaded:
      ContentUnavailableView(
        "No Images",
        systemImage: "photo.on.rectangle.angled",
        description: Text("Images you make in this project appear here.")
      )
    }
  }

  /// Pinching out shows fewer, larger cells; each step needs a further 30% of pinch.
  private var pinch: some Gesture {
    MagnifyGesture(minimumScaleDelta: 0.05)
      .onChanged { value in
        let ratio = value.magnification / pinchBaseline
        guard ratio > 1.3 || ratio < 1 / 1.3 else { return }
        pinchBaseline = value.magnification
        let next = GridLayout.step(preferredColumns, zoomIn: ratio > 1)
        guard next != preferredColumns else { return }
        withAnimation(.smooth) { preferredColumns = next }
      }
      .onEnded { _ in pinchBaseline = 1 }
  }

  private var subtitle: String {
    if model.filter.isActive {
      guard !model.canLoadMore, let total = model.total else { return model.filter.summary }
      return "\(Self.filteredCount(model.images.count, of: total)) · \(model.filter.summary)"
    }
    if let total = model.total { return Self.count(total) }
    return project.imageCount.map(Self.count) ?? ""
  }

  private var bannerError: GalleryError? {
    guard !model.images.isEmpty, !model.isProjectGone else { return nil }
    return model.error
  }

  /// Keeps each " · " separator off the start of a line; lines may still break after it or after a comma.
  static func wrappable(_ summary: String) -> String {
    summary.replacing(" · ", with: "\u{00A0}· ")
  }

  /// "312 of 500".
  static func filteredCount(_ count: Int, of total: Int) -> String {
    "\(count.formatted()) of \(total.formatted())"
  }

  static func count(_ total: Int) -> String {
    total == 1 ? "1 image" : "\(total.formatted()) images"
  }
}
