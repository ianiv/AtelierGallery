import AVKit
import SwiftUI
import UIKit

/// One video in the viewer: its large thumbnail as a poster with a Play button. Nothing is fetched until Play; then
/// the Mac prepares the file, it downloads, and it plays with the system's controls.
///
/// Only the current page plays. Leaving the page or the viewer closing stops the player and lets go of it, so there is
/// never more than one. Going to the background lets go of the player too, but a fetch under way carries on as a
/// background task, so the video is ready to play on return.
struct VideoPage: View {
  let image: GalleryImage
  let project: ProjectID
  let context: GalleryContext
  let isCurrent: Bool
  /// The screen's safe area, which the pager ignores.
  let safeArea: EdgeInsets
  /// How much of the bottom the viewer's own controls cover, so the player's controls stay clear of them.
  let bottomInset: CGFloat
  let onSingleTap: () -> Void

  @Environment(\.scenePhase) private var scenePhase
  @State private var poster: UIImage?
  @State private var posterFailure: GalleryError?
  @State private var maxPixel: Int?
  @State private var playback: VideoPlayback?
  /// Set by Play; the page fetches the file for as long as it is set.
  @State private var request: UUID?

  init(
    image: GalleryImage,
    project: ProjectID,
    context: GalleryContext,
    isCurrent: Bool,
    safeArea: EdgeInsets,
    bottomInset: CGFloat,
    gridSpec: GridThumbnailSpec?,
    onSingleTap: @escaping () -> Void
  ) {
    self.image = image
    self.project = project
    self.context = context
    self.isCurrent = isCurrent
    self.safeArea = safeArea
    self.bottomInset = bottomInset
    self.onSingleTap = onSingleTap
    let seed = gridSpec.flatMap { spec in
      context.thumbnails.cached(context.thumbnailKey(image.id, in: project, size: spec.size), maxPixel: spec.maxPixel)
    }
    _poster = State(initialValue: seed)
  }

  private var download: VideoDownload {
    context.videos.downloads.download(for: image.id, in: project)
  }

  var body: some View {
    ZStack {
      if let playback {
        VideoPlayer(player: playback.player)
          .focusable(false)
          .simultaneousGesture(TapGesture().onEnded(onSingleTap))
          .padding(.top, safeArea.top)
          .padding(.bottom, safeArea.bottom + bottomInset)
          .accessibilityIdentifier("video.player")
          .background(alignment: .topLeading) { playbackState(playback) }
          .transition(.opacity)
      } else {
        posterView
          .overlay { centre }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background {
      if isCurrent { shortcut }
    }
    .animation(.smooth, value: playback == nil)
    .animation(.smooth, value: request == nil)
    .onGeometryChange(for: Int.self, of: { ViewerSizing.maxPixel(for: $0.size) }) { maxPixel = $0 }
    .task(id: maxPixel) { await loadPoster() }
    .task(id: request) { await fetch() }
    .onChange(of: isCurrent) { _, current in
      if !current { stop() }
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .background { releasePlayer() }
    }
    .onDisappear { stop() }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("viewer.page.\(image.id.rawValue)")
  }

  private var posterView: some View {
    Color.clear
      .overlay {
        if let poster {
          Image(uiImage: poster)
            .resizable()
            .scaledToFit()
        } else if let posterFailure {
          ContentUnavailableView(posterFailure.title, systemImage: posterFailure.symbolName)
        }
      }
      .contentShape(.rect)
      .onTapGesture(perform: onSingleTap)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(image.accessibilitySummary)
      .accessibilityHint(image.prompt)
      .accessibilityAddTraits(.isImage)
      .ignoresSafeArea()
  }

  @ViewBuilder
  private var centre: some View {
    if request != nil {
      VideoFetchStatus(download: download) { request = nil }
        .transition(.opacity.combined(with: .scale(scale: 0.9)))
    } else if let error = download.error {
      VideoFailure(error: error, retry: play)
        .transition(.opacity)
    } else {
      Button("Play video", systemImage: "play.fill", action: play)
        .labelStyle(.iconOnly)
        .font(.system(size: 34))
        .frame(width: 64, height: 64)
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .controlSize(.extraLarge)
        .accessibilityIdentifier("video.play")
        .transition(.opacity)
    }
  }

  /// Space plays and pauses, as it does in other players. The player itself can't take focus, so its own Space
  /// handling never toggles a second time.
  private var shortcut: some View {
    Button(playback?.isPlaying == true ? "Pause" : "Play") {
      if let playback {
        playback.togglePlayback()
      } else if request == nil {
        play()
      }
    }
    .keyboardShortcut(.space, modifiers: [])
    .frame(width: 0, height: 0)
    .opacity(0)
    .accessibilityHidden(true)
    .allowsHitTesting(false)
  }

  /// For UI tests and VoiceOver: whether the video is playing and muted.
  private func playbackState(_ playback: VideoPlayback) -> some View {
    Color.clear
      .frame(width: 1, height: 1)
      .accessibilityElement()
      .accessibilityLabel("Video playback")
      .accessibilityValue("\(playback.isPlaying ? "Playing" : "Paused"), \(playback.isMuted ? "muted" : "sound on")")
      .accessibilityIdentifier("video.state")
  }

  private func play() {
    download.dismissError()
    request = UUID()
  }

  private func fetch() async {
    guard let request else { return }
    let store = context.videos
    let image = image.id
    let project = project
    do {
      let file = try await BackgroundExecution.run(named: "Download video") {
        try await store.file(for: image, in: project)
      }
      guard self.request == request else { return }
      self.request = nil
      guard isCurrent, scenePhase == .active else { return }
      start(file)
    } catch {
      if self.request == request { self.request = nil }
    }
  }

  private func start(_ file: OriginalFile) {
    playback?.stop()
    let key = OriginalKey(project: project, image: image.id)
    let playback = VideoPlayback(url: file.url, lease: context.videos.leases.hold(key))
    self.playback = playback
    playback.play()
    #if DEBUG
    if LaunchOptions.current.togglesVideoMute { playback.player.isMuted.toggle() }
    #endif
  }

  private func stop() {
    request = nil
    download.dismissError()
    releasePlayer()
  }

  private func releasePlayer() {
    playback?.stop()
    playback = nil
  }

  private func loadPoster() async {
    guard let maxPixel else { return }
    let key = context.thumbnailKey(image.id, in: project, size: .large)
    if let cached = context.thumbnails.cached(key, maxPixel: maxPixel) {
      poster = cached
      return
    }
    do {
      poster = try await context.thumbnails.image(for: key, maxPixel: maxPixel)
      posterFailure = nil
    } catch let error as GalleryError {
      posterFailure = error
    } catch {
      return
    }
  }
}

/// While Play waits for the Mac and then the download, in a glass card with Cancel.
private struct VideoFetchStatus: View {
  let download: VideoDownload
  let cancel: () -> Void

  var body: some View {
    RetryCountdownTimeline(isWaiting: download.isWaitingToRetry) { date in
      let message = VideoStatusText.message(for: download, at: date)
      VStack(spacing: 14) {
        HStack(spacing: 10) {
          if let fraction = VideoStatusText.fraction(of: download) {
            UpgradeProgressRing(progress: fraction, isBare: true)
          } else {
            ProgressView()
          }
          Text(message)
            .font(.subheadline.weight(.medium))
            .monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Video")
        .accessibilityValue(message)
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityIdentifier("video.status")
        Button("Cancel", role: .cancel, action: cancel)
          .buttonStyle(.glass)
          .accessibilityIdentifier("video.cancel")
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 16)
      .glassEffect(.regular, in: .rect(cornerRadius: 24))
    }
  }
}

/// Why the video couldn't be fetched, with Try Again.
private struct VideoFailure: View {
  let error: GalleryError
  let retry: () -> Void

  var body: some View {
    VStack(spacing: 12) {
      Label(error.title, systemImage: error.symbolName)
        .font(.headline)
      Text("\(error.explanation) \(error.recovery)")
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
      Button("Try Again", systemImage: "arrow.clockwise", action: retry)
        .buttonStyle(.glassProminent)
        .accessibilityIdentifier("video.retry")
    }
    .padding(20)
    .frame(maxWidth: 340)
    .glassEffect(.regular, in: .rect(cornerRadius: 24))
    .padding(.horizontal, 24)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("video.error")
  }
}

/// What a video's fetch is doing, in words, for the viewer and the share modal.
enum VideoStatusText {
  static func message(for download: VideoDownload, at date: Date) -> String {
    switch download.state {
    case .waitingToRetry:
      busy(retryDate: download.retryDate, at: date)
    case .downloading:
      downloading(download.fraction)
    case .preparing(let progress):
      preparing(progress)
    case .idle, .ready, .failed:
      preparing(nil)
    }
  }

  static func busy(retryDate: Date?, at date: Date) -> String {
    "Mac is busy. \(OriginalDownloadStatus.countdown(to: retryDate, at: date))"
  }

  static func preparing(_ progress: Double?) -> String {
    guard let progress else { return "Mac is preparing video…" }
    return "Mac is preparing video… \(OriginalDownloadStatus.percent(progress))"
  }

  static func downloading(_ fraction: Double) -> String {
    "Downloading \(OriginalDownloadStatus.percent(fraction))"
  }

  /// How far along, when that is known.
  static func fraction(of download: VideoDownload) -> Double? {
    switch download.state {
    case .preparing(let progress): progress
    case .downloading: download.fraction
    default: nil
    }
  }
}
