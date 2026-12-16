import SwiftUI

struct ViewerView: View {
  let grid: GridModel
  let start: ImageID
  let context: GalleryContext
  let zoomNamespace: Namespace.ID

  @Environment(AppModel.self) private var app
  @State private var modelBox = LazyBox<ViewerModel>()
  @State private var safeArea = EdgeInsets()

  private var model: ViewerModel {
    modelBox { ViewerModel(grid: grid, start: start) }
  }

  var body: some View {
    @Bindable var model = model
    content
      .onGeometryChange(for: EdgeInsets.self, of: \.safeAreaInsets) { safeArea = $0 }
      .background(model.isChromeHidden ? Color.black : Color(.systemBackground))
      .navigationTitle(model.positionText)
      .navigationSubtitle(model.current.map { $0.createdAt.formatted(date: .abbreviated, time: .shortened) } ?? "")
      .navigationBarTitleDisplayMode(.inline)
      .toolbarVisibility(model.isChromeHidden ? .hidden : .visible, for: .navigationBar)
      .persistentSystemOverlays(model.isChromeHidden ? .hidden : .automatic)
      .overlay(alignment: .bottom) {
        VStack(spacing: 0) {
          if let pageError = model.pageError {
            StatusBanner(error: pageError, isRetrying: model.grid.isLoadingPage) { model.grid.retry() }
              .transition(.move(edge: .bottom).combined(with: .opacity))
          }
          if !model.isChromeHidden, model.current != nil {
            controls
              .transition(.move(edge: .bottom).combined(with: .opacity))
          }
        }
        .animation(.smooth, value: model.pageError)
      }
      .inspector(isPresented: $model.isShowingInfo) {
        Group {
          if let image = model.current {
            MetadataView(image: image)
          } else {
            ContentUnavailableView("No Image", systemImage: "photo")
          }
        }
        .presentationDetents([.medium, .large])
        .inspectorColumnWidth(min: 280, ideal: 340, max: 420)
      }
      .navigationTransition(.zoom(sourceID: model.currentID ?? model.start, in: zoomNamespace))
      .task(id: model.startAttempt) { await model.resolveStart() }
      .onChange(of: model.currentID, initial: true) { model.currentChanged() }
      .onChange(of: model.isChromeHidden) { _, hidden in app.hidesStatusBar = hidden }
      .onDisappear { app.hidesStatusBar = false }
  }

  @ViewBuilder
  private var content: some View {
    switch model.startState {
    case .resolving:
      ProgressView()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    case .missing(let error):
      ContentUnavailableView {
        Label(error?.title ?? "Image Not Found", systemImage: error?.symbolName ?? "questionmark.square.dashed")
      } description: {
        Text(error.map { "\($0.explanation)\n\n\($0.recovery)" } ?? "It may have been deleted in Atelier.")
      } actions: {
        if error != nil {
          Button("Try Again") { model.retryStart() }
            .buttonStyle(.glassProminent)
            .accessibilityIdentifier("viewer.retry")
        }
      }
    case .ready:
      pager
    }
  }

  private var pager: some View {
    @Bindable var model = model
    return ScrollView(.horizontal) {
      LazyHStack(spacing: 0) {
        ForEach(model.grid.images) { image in
          ViewerPage(
            image: image,
            project: model.grid.project,
            context: context,
            isCurrent: image.id == model.currentID,
            safeArea: safeArea,
            gridSpec: model.grid.thumbnailSpec,
            onSingleTap: toggleChrome,
            onZoomChange: { isZoomed in
              if image.id == model.currentID { model.zoomChanged(isZoomed: isZoomed) }
            }
          )
          .containerRelativeFrame([.horizontal, .vertical])
        }
      }
      .scrollTargetLayout()
    }
    .scrollTargetBehavior(.paging)
    .scrollPosition(id: $model.currentID)
    .scrollDisabled(model.isZoomed)
    .scrollIndicators(.hidden)
    // Horizontal safe areas stay, so an iPad inspector sits beside the image instead of over it.
    .ignoresSafeArea(edges: .vertical)
    .clipped()
    .accessibilityIdentifier("viewer.pager")
  }

  private var controls: some View {
    GlassEffectContainer(spacing: 16) {
      HStack(spacing: 16) {
        Button("Share", systemImage: "square.and.arrow.up") {}
          .disabled(true)
          .accessibilityIdentifier("viewer.share")
        Spacer(minLength: 0)
        if let current = model.current, current.isVideo {
          Label(videoLabel(current), systemImage: "video")
            .labelStyle(.titleAndIcon)
            .font(.footnote.weight(.medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .glassEffect(.regular, in: .capsule)
            .accessibilityIdentifier("viewer.videoInfo")
        }
        Spacer(minLength: 0)
        Button("Info", systemImage: model.isShowingInfo ? "info.circle.fill" : "info.circle") {
          model.isShowingInfo.toggle()
        }
        .accessibilityIdentifier("viewer.info")
      }
      .labelStyle(.iconOnly)
      .buttonStyle(.glass)
      .controlSize(.large)
      .buttonBorderShape(.circle)
    }
    .padding(.horizontal, 20)
    .padding(.bottom, 8)
  }

  private func videoLabel(_ image: GalleryImage) -> String {
    guard let video = image.video else { return "Video · first frame" }
    return "Video \(VideoBadge.format(video.durationSeconds)) · first frame"
  }

  private func toggleChrome() {
    withAnimation(.easeInOut(duration: 0.2)) { model.isChromeHidden.toggle() }
  }
}
