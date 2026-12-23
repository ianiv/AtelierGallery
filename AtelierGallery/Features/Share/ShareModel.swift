import Observation
import UIKit

/// What the share sheet is given: a file on disk, named as the Mac named it.
struct ShareItem: Equatable {
  let file: OriginalFile
  let title: String
  /// The small thumbnail, shown as the sheet's icon so it never decodes the full PNG.
  let icon: UIImage?

  static func == (lhs: ShareItem, rhs: ShareItem) -> Bool {
    lhs.file == rhs.file && lhs.title == rhs.title
  }
}

/// Shows the system share sheet for an item.
protocol SharePresenting: AnyObject {
  /// The control the sheet points at on iPad.
  var anchor: UIView? { get set }

  /// Presents the sheet and calls `completion` once it has gone, whatever the user chose.
  func present(_ item: ShareItem, completion: @escaping () -> Void)
}

/// One viewer's share: gets the original, or a video's file, (and strips its metadata, if asked) while a modal shows
/// progress, then hands the file to the share sheet once the modal has gone.
///
/// A file already on disk skips the modal. If the app leaves the foreground and the download is cut off, it
/// starts again once when the app returns.
@Observable
final class ShareModel {
  typealias BackgroundRunner =
    @MainActor (String, @escaping @Sendable () async throws -> OriginalFile) async throws -> OriginalFile
  typealias Thumbnail = @MainActor (ImageID, ProjectID) async -> UIImage?
  typealias Strip = @Sendable (OriginalFile, OriginalKey) async throws -> OriginalFile

  enum Step: Equatable {
    /// The file is on its way; its `OriginalDownload`, or a video's `VideoDownload`, says how far.
    case fetching
    /// Removing metadata from the downloaded original.
    case preparing
    case failed(GalleryError)
  }

  enum Phase: Equatable {
    case idle
    /// Looking for the original on disk. Nothing is shown yet, so a cached original doesn't flash the modal.
    case checking(OriginalKey)
    case working(OriginalKey, Step)
    /// Done while the app was in the background; hands off when it is active again.
    case ready(ShareItem)
    /// Waiting for the modal to go before presenting the share sheet.
    case handingOff(ShareItem)
    case presenting(ShareItem)
  }

  struct Request: Equatable {
    let image: GalleryImage
    let project: ProjectID
    let removesMetadata: Bool
    /// Shares the video's file rather than its poster frame.
    let sharesVideo: Bool

    var key: OriginalKey { OriginalKey(project: project, image: image.id) }
  }

  /// How long stripping a cached original may take before the modal appears to say so.
  static let preparingDelay: Duration = .milliseconds(300)
  /// How long the share sheet waits for the thumbnail it shows as its icon.
  static let iconWait: Duration = .milliseconds(200)

  private(set) var phase = Phase.idle
  private(set) var request: Request?
  let downloads: OriginalDownloads
  let videoDownloads: VideoDownloads?
  @ObservationIgnored let presenter: any SharePresenting

  /// Fed from the scene phase. A share that finishes while this is false waits for it to be true.
  var isSceneActive = true {
    didSet {
      if oldValue != isSceneActive { sceneActivityChanged() }
    }
  }

  @ObservationIgnored private let store: OriginalStore
  @ObservationIgnored private let videos: VideoStore?
  /// Keeps the video being shared from being trimmed until the share ends.
  @ObservationIgnored private var lease: VideoLease?
  @ObservationIgnored private let stripVideo: Strip
  @ObservationIgnored private let runInBackground: BackgroundRunner
  @ObservationIgnored private let thumbnail: Thumbnail
  @ObservationIgnored private let strip: Strip
  @ObservationIgnored private let preparingDelay: Duration
  @ObservationIgnored private var attempt: UUID?
  @ObservationIgnored private var work: Task<Void, Never>?
  @ObservationIgnored private var preview: Task<UIImage?, Never>?
  @ObservationIgnored private var wasInactiveDuringAttempt = false
  @ObservationIgnored private var hasResumed = false
  @ObservationIgnored private var resumesOnActive = false

  init(
    store: OriginalStore,
    videos: VideoStore? = nil,
    presenter: any SharePresenting,
    preparingDelay: Duration = ShareModel.preparingDelay,
    runInBackground: @escaping BackgroundRunner = { try await BackgroundExecution.run(named: $0, operation: $1) },
    thumbnail: @escaping Thumbnail = { _, _ in nil },
    strip: Strip? = nil,
    stripVideo: Strip? = nil
  ) {
    self.store = store
    self.videos = videos
    downloads = store.downloads
    videoDownloads = videos?.downloads
    self.presenter = presenter
    self.preparingDelay = preparingDelay
    self.runInBackground = runInBackground
    self.thumbnail = thumbnail
    let cache = store.cache
    self.strip = strip ?? { file, key in try await cache.strippedCopy(of: file, for: key) }
    let videoCache = videos?.cache
    self.stripVideo =
      stripVideo ?? { file, key in
        guard let videoCache else { throw GalleryError.storageFailure("Videos aren't available.") }
        return try await videoCache.strippedCopy(of: file, for: key)
      }
  }

  convenience init(context: GalleryContext) {
    self.init(
      store: context.originals,
      videos: context.videos,
      presenter: SharePresenter(),
      thumbnail: { image, project in
        let key = context.thumbnailKey(image, in: project, size: .small)
        return try? await context.thumbnails.image(for: key, maxPixel: 512)
      }
    )
  }

  var isIdle: Bool { phase == .idle }

  var isShowingModal: Bool {
    switch phase {
    case .working, .ready: true
    case .idle, .checking, .handingOff, .presenting: false
    }
  }

  /// Shares `image`'s original, or its video file when `asVideo`, or does nothing if a share is already under way.
  func start(_ image: GalleryImage, in project: ProjectID, removingMetadata: Bool, asVideo: Bool = false) {
    guard phase == .idle else { return }
    let request = Request(
      image: image,
      project: project,
      removesMetadata: removingMetadata,
      sharesVideo: asVideo && videos != nil
    )
    self.request = request
    lease = request.sharesVideo ? videos?.leases.hold(request.key) : nil
    hasResumed = false
    resumesOnActive = false
    dismissError(for: request)
    preview = Task { await thumbnail(image.id, project) }
    launch(request, as: .checking(request.key))
  }

  func retry() {
    guard case .working(let key, .failed) = phase, let request, request.key == key else { return }
    dismissError(for: request)
    hasResumed = false
    launch(request, as: .working(key, .fetching))
  }

  /// Stops waiting for the original. The download itself stops only if nothing else, such as a zoomed-in page, is
  /// waiting for it too.
  func cancel() {
    if case .presenting = phase { return }
    attempt = nil
    work?.cancel()
    work = nil
    preview?.cancel()
    preview = nil
    resumesOnActive = false
    if let request { dismissError(for: request) }
    request = nil
    endLease()
    phase = .idle
  }

  /// The modal has gone: present the share sheet if that is why it went, or stop if something else closed it.
  func modalDidDismiss() {
    switch phase {
    case .handingOff(let item): present(item)
    case .working, .ready: cancel()
    case .idle, .checking, .presenting: break
    }
  }

  /// The fetch view's state for `request`: the original's download, or the video's.
  func videoDownload(for request: Request) -> VideoDownload? {
    request.sharesVideo ? videoDownloads?.download(for: request.key) : nil
  }

  // MARK: - Private

  private func endLease() {
    lease?.end()
    lease = nil
  }

  private func dismissError(for request: Request) {
    if let video = videoDownload(for: request) {
      video.dismissError()
    } else {
      downloads.download(for: request.key).dismissError()
    }
  }

  private func launch(_ request: Request, as phase: Phase) {
    let id = UUID()
    attempt = id
    wasInactiveDuringAttempt = !isSceneActive
    self.phase = phase
    work = Task { await run(request, attempt: id) }
  }

  private func run(_ request: Request, attempt id: UUID) async {
    let key = request.key
    let videos = request.sharesVideo ? videos : nil
    let cached =
      if let videos {
        await videos.cachedFile(for: key.image, in: key.project)
      } else {
        await store.cachedFile(for: key.image, in: key.project)
      }
    if let cached {
      guard attempt == id else { return }
      await deliver(cached, for: request, attempt: id)
      return
    }
    guard attempt == id else { return }
    phase = .working(key, .fetching)
    let store = store
    do {
      let file = try await runInBackground(videos == nil ? "Share original" : "Share video") {
        if let videos { return try await videos.file(for: key.image, in: key.project) }
        return try await store.file(for: key.image, in: key.project)
      }
      guard attempt == id else { return }
      await deliver(file, for: request, attempt: id)
    } catch {
      guard attempt == id else { return }
      fail(error, for: request)
    }
  }

  private func deliver(_ original: OriginalFile, for request: Request, attempt id: UUID) async {
    let key = request.key
    var file = original
    if request.removesMetadata {
      let reveal = revealPreparing(for: key, attempt: id)
      do {
        file = try await (request.sharesVideo ? stripVideo : strip)(original, key)
      } catch {
        reveal.cancel()
        guard attempt == id else { return }
        phase = .working(key, .failed(error as? GalleryError ?? .storageFailure(error.localizedDescription)))
        return
      }
      reveal.cancel()
      guard attempt == id else { return }
    }
    let icon = await previewImage()
    guard attempt == id else { return }
    let title = request.image.isVideo && !request.sharesVideo ? "Poster Frame · \(file.filename)" : file.filename
    let item = ShareItem(file: file, title: title, icon: icon)
    if case .checking = phase {
      present(item)
    } else {
      phase = isSceneActive ? .handingOff(item) : .ready(item)
    }
  }

  /// Shows "Preparing" at once if the modal is up, or after `preparingDelay` if stripping a cached original is slow.
  private func revealPreparing(for key: OriginalKey, attempt id: UUID) -> Task<Void, Never> {
    if isShowingModal {
      phase = .working(key, .preparing)
      return Task {}
    }
    let delay = preparingDelay
    return Task { [weak self] in
      try? await Task.sleep(for: delay)
      guard !Task.isCancelled, let self, self.attempt == id, case .checking = self.phase else { return }
      self.phase = .working(key, .preparing)
    }
  }

  private func fail(_ error: any Error, for request: Request) {
    let key = request.key
    let galleryError = error as? GalleryError
    let wasCutOff = galleryError?.isConnectivityProblem ?? (error is CancellationError)
    if wasCutOff, wasInactiveDuringAttempt || !isSceneActive, !hasResumed {
      hasResumed = true
      phase = .working(key, .fetching)
      dismissError(for: request)
      if isSceneActive {
        launch(request, as: .working(key, .fetching))
      } else {
        attempt = nil
        resumesOnActive = true
      }
      return
    }
    phase = .working(key, .failed(galleryError ?? .unreachable(.networkConnectionLost)))
  }

  private func sceneActivityChanged() {
    if !isSceneActive {
      if case .working(_, .fetching) = phase { wasInactiveDuringAttempt = true }
      return
    }
    if case .ready(let item) = phase {
      phase = .handingOff(item)
    } else if resumesOnActive, let request {
      resumesOnActive = false
      dismissError(for: request)
      launch(request, as: .working(request.key, .fetching))
    }
  }

  private func previewImage() async -> UIImage? {
    guard let preview else { return nil }
    let wait = Self.iconWait
    let timeout = Task {
      try? await Task.sleep(for: wait)
      preview.cancel()
    }
    defer { timeout.cancel() }
    return await preview.value
  }

  private func present(_ item: ShareItem) {
    phase = .presenting(item)
    presenter.present(item) { [weak self] in
      guard let self, case .presenting(let shown) = self.phase, shown == item else { return }
      self.request = nil
      self.preview = nil
      self.work = nil
      self.endLease()
      self.phase = .idle
    }
  }
}
