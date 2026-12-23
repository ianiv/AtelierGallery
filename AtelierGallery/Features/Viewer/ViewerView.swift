import SwiftUI

struct ViewerView: View {
  let grid: GridModel
  let start: ImageID
  let context: GalleryContext
  let zoomNamespace: Namespace.ID

  @Environment(AppModel.self) private var app
  @Environment(\.scenePhase) private var scenePhase
  @State private var modelBox = LazyBox<ViewerModel>()
  @State private var shareBox = LazyBox<ShareModel>()
  @State private var safeArea = EdgeInsets()
  @State private var controlsHeight: CGFloat = 0
  /// The project's videos already on this device, listed off the main thread while the Mac hasn't answered.
  @State private var offlineVideos: Set<ImageID> = []
  /// Set by Try Again after an original failed; the view fetches it for as long as the viewer is open.
  @State private var originalRequest: OriginalKey?

  private var model: ViewerModel {
    modelBox { ViewerModel(grid: grid, start: start) }
  }

  private var share: ShareModel {
    shareBox { ShareModel(context: context) }
  }

  var body: some View {
    @Bindable var model = model
    content
      .onGeometryChange(for: EdgeInsets.self, of: \.safeAreaInsets) { safeArea = $0 }
      .background(model.isChromeHidden ? Color.black : Color(.systemBackground))
      .navigationTitle(model.positionText)
      .navigationSubtitle(model.current.map { $0.createdAt.formatted(date: .abbreviated, time: .shortened) } ?? "")
      .navigationBarTitleDisplayMode(.inline)
      .task(id: app.serverInfo == nil) {
        guard app.serverInfo == nil else { return }
        offlineVideos = await context.videos.cache.cachedImages(in: model.grid.project)
      }
      .toolbarVisibility(model.isChromeHidden ? .hidden : .visible, for: .navigationBar)
      .persistentSystemOverlays(model.isChromeHidden ? .hidden : .automatic)
      .overlay(alignment: .top) {
        if let current = model.current, let download = currentDownload, download.isActive, share.isIdle {
          OriginalDownloadStatus(download: download, isPoster: current.isVideo)
            .padding(.top, 8)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
      }
      .animation(.smooth, value: (currentDownload?.isActive ?? false) && share.isIdle)
      .overlay(alignment: .bottom) {
        VStack(spacing: 0) {
          if let pageError = model.pageError {
            StatusBanner(error: pageError, isRetrying: model.grid.isLoadingPage) { model.grid.retry() }
              .transition(.move(edge: .bottom).combined(with: .opacity))
          }
          if canRate, let failure = model.grid.ratings.failure {
            StatusBanner(
              ratingFailure: failure, retry: { model.grid.ratings.retry() },
              dismiss: { model.grid.ratings.dismissFailure() }
            )
            .accessibilityIdentifier("rating.error")
            .transition(.move(edge: .bottom).combined(with: .opacity))
          }
          if let current = model.current, let error = currentDownload?.error, share.isIdle {
            StatusBanner(error: error) {
              originalRequest = OriginalKey(project: model.grid.project, image: current.id)
            }
            .accessibilityIdentifier("viewer.originalError")
            .transition(.move(edge: .bottom).combined(with: .opacity))
          }
          if !model.isChromeHidden, model.current != nil {
            controls
              .transition(.move(edge: .bottom).combined(with: .opacity))
          }
        }
        .animation(.smooth, value: model.pageError)
        .animation(.smooth, value: currentDownload?.error)
        .animation(.smooth, value: model.grid.ratings.failure)
      }
      .background {
        RatingShortcuts(isEnabled: canRate && model.current != nil && share.isIdle && !model.isShowingInfo) { rating in
          if let current = model.currentID { model.grid.ratings.set(rating, for: current) }
        }
      }
      .sensoryFeedback(.error, trigger: model.grid.ratings.failureCount) { _, _ in
        app.path.last == .viewer(grid.project, start: start)
      }
      .sheet(
        isPresented: Binding(get: { share.isShowingModal }, set: { _ in }),
        onDismiss: { share.modalDidDismiss() },
        content: { ShareProgressView(share: share) }
      )
      .onChange(of: scenePhase, initial: true) { share.isSceneActive = scenePhase == .active }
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
      .onChange(of: model.currentID, initial: true) { previous, _ in
        if let previous, previous != model.currentID {
          context.originals.downloads.download(for: previous, in: model.grid.project).dismissError()
        }
        model.currentChanged()
      }
      .task(id: originalRequest) {
        guard let originalRequest else { return }
        context.originals.downloads.download(for: originalRequest).dismissError()
        _ = try? await context.originals.file(for: originalRequest.image, in: originalRequest.project)
        if self.originalRequest == originalRequest { self.originalRequest = nil }
      }
      .onChange(of: model.isChromeHidden) { _, hidden in app.hidesStatusBar = hidden }
      .onDisappear {
        share.cancel()
        app.hidesStatusBar = false
        currentDownload?.dismissError()
      }
  }

  @ViewBuilder
  private var content: some View {
    switch model.startState {
    case .resolving:
      ProgressView()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    case .missing(let error):
      ContentUnavailableView {
        Label(missingTitle(error), systemImage: error?.symbolName ?? "questionmark.square.dashed")
      } description: {
        Text(missingDescription(error))
      } actions: {
        if model.canRetryStart {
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
          page(for: image)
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

  @ViewBuilder
  private func page(for image: GalleryImage) -> some View {
    if playsVideo(image) {
      VideoPage(
        image: image,
        project: model.grid.project,
        context: context,
        isCurrent: image.id == model.currentID,
        safeArea: safeArea,
        bottomInset: model.isChromeHidden ? 0 : controlsHeight,
        gridSpec: model.grid.thumbnailSpec,
        onSingleTap: toggleChrome
      )
    } else {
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
    }
  }

  /// A video plays when the Mac serves video files. Before the Mac has answered, or when it can't be reached, a video
  /// already on this device still plays.
  private func playsVideo(_ image: GalleryImage) -> Bool {
    guard image.isVideo else { return false }
    if let info = app.serverInfo { return info.supportsVideo }
    return offlineVideos.contains(image.id)
  }

  static let controlGap: CGFloat = 12

  /// Share, the stars and Info in one row. With the stars there, a video's label sits in a smaller capsule above.
  private var controls: some View {
    GlassEffectContainer(spacing: 16) {
      VStack(spacing: 10) {
        if canRate, let current = model.current, current.isVideo {
          videoInfo(current, compact: true)
        }
        HStack(spacing: 0) {
          if let current = model.current {
            ShareControl(image: current, project: model.grid.project, share: share, sharesVideo: playsVideo(current))
              .id(current.id)
          }
          Spacer(minLength: Self.controlGap)
          if let current = model.current {
            if canRate {
              StarRatingControl(rating: current.rating) { model.grid.ratings.set($0, for: current.id) }
                .id(current.id)
            } else if current.isVideo {
              videoInfo(current, compact: false)
            }
          }
          Spacer(minLength: Self.controlGap)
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
    }
    .padding(.horizontal, 20)
    .padding(.bottom, 8)
    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { controlsHeight = $0 }
  }

  private func videoInfo(_ image: GalleryImage, compact: Bool) -> some View {
    Label(videoLabel(image), systemImage: "video")
      .labelStyle(.titleAndIcon)
      .font(compact ? .caption.weight(.medium) : .footnote.weight(.medium))
      .padding(.horizontal, compact ? 10 : 14)
      .padding(.vertical, compact ? 6 : 10)
      .glassEffect(.regular, in: .capsule)
      .accessibilityLabel(videoAccessibilityLabel(image))
      .accessibilityIdentifier("viewer.videoInfo")
  }

  private var canRate: Bool { app.serverInfo?.supportsRating == true }

  private var currentDownload: OriginalDownload? {
    model.currentID.map { context.originals.downloads.download(for: $0, in: model.grid.project) }
  }

  private func missingTitle(_ error: GalleryError?) -> String {
    if let error { return error.title }
    return model.canRetryStart ? "Couldn't Load the Image" : "Image Not Found"
  }

  private func missingDescription(_ error: GalleryError?) -> String {
    if let error { return "\(error.explanation)\n\n\(error.recovery)" }
    return model.canRetryStart
      ? "The project's images stopped loading before this one."
      : model.grid.filter.isActive
        ? "It doesn't match the filter (\(model.grid.filter.summary)), or it was deleted in Atelier."
        : "It may have been deleted in Atelier."
  }

  private func videoLabel(_ image: GalleryImage) -> String {
    let suffix = playsVideo(image) ? "" : " · first frame"
    guard let video = image.video else { return "Video\(suffix)" }
    return "Video \(VideoBadge.format(video.durationSeconds))\(suffix)"
  }

  private func videoAccessibilityLabel(_ image: GalleryImage) -> String {
    let suffix = playsVideo(image) ? "" : ", first frame"
    guard let video = image.video else { return "Video\(suffix)" }
    let duration = Duration.seconds(max(video.durationSeconds, 0).rounded(.up)).formatted(.units(width: .wide))
    return "Video, \(duration)\(suffix)"
  }

  private func toggleChrome() {
    withAnimation(.easeInOut(duration: 0.2)) { model.isChromeHidden.toggle() }
  }
}
