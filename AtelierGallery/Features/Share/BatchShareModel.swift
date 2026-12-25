import Observation
import UIKit

/// A share of up to `GridSelection.limit` items: gets every file (and strips their metadata, if asked) while a modal
/// shows progress, then hands them all to one share sheet once the modal has gone.
///
/// All or nothing: if any item can't be had, nothing is shared and the modal says so. Try Again fetches only what is
/// missing; finished files are kept, held by leases so trimming the cache can't remove them. Items cut off while the app
/// is in the background start again every time it returns.
///
/// Originals are fetched two at a time, which matches the renders the Mac runs at once, so none waits in its queue
/// holding a connection. Videos are all asked for at once: the Mac queues up to five encodes and runs them back to back.
@Observable
final class BatchShareModel {
  typealias BackgroundRunner = @MainActor (String, @escaping @Sendable () async -> Void) async throws -> Void
  typealias FreeSpace = @MainActor () -> Int64?

  static let originalConcurrency = 2
  /// Room for five originals and their stripped copies, with some to spare.
  static let requiredFreeSpace: Int64 = 500_000_000

  private(set) var phase = Phase.idle
  private(set) var requests: [ShareModel.Request] = []
  private(set) var states: [ItemState] = []
  /// Whether the progress sheet has appeared since it was last dismissed. A batch that gets ready in the background
  /// before the sheet appeared presents the share sheet directly on return, since a sheet SwiftUI never showed never
  /// calls `onDismiss`.
  private(set) var isModalOnScreen = false
  let downloads: OriginalDownloads
  let videoDownloads: VideoDownloads?
  @ObservationIgnored let presenter: any SharePresenting

  /// Fed from the scene phase. A share that finishes while this is false waits for it to be true.
  var isSceneActive = true {
    didSet {
      if oldValue != isSceneActive { sceneActivityChanged() }
    }
  }

  @ObservationIgnored let source: ShareFileSource
  @ObservationIgnored private let runInBackground: BackgroundRunner
  @ObservationIgnored private let thumbnail: ShareModel.Thumbnail
  @ObservationIgnored private let freeSpace: FreeSpace
  @ObservationIgnored private let folderRoot: URL
  @ObservationIgnored private let originalConcurrency: Int
  @ObservationIgnored private let preparingDelay: Duration
  @ObservationIgnored private var leases: [FileLease] = []
  @ObservationIgnored private var folder: ShareBatchFolder?
  @ObservationIgnored private var attempt: UUID?
  /// Holds the model until the fetches finish or `cancel()` stops them.
  @ObservationIgnored private var work: Task<Void, Never>?
  @ObservationIgnored private var reveal: Task<Void, Never>?
  @ObservationIgnored private var preview: Task<UIImage?, Never>?
  @ObservationIgnored private var wasInactiveDuringAttempt = false
  @ObservationIgnored private var resumesOnActive = false
  @ObservationIgnored private var onCompleted: (() -> Void)?

  init(
    store: OriginalStore,
    videos: VideoStore? = nil,
    presenter: any SharePresenting,
    originalConcurrency: Int = BatchShareModel.originalConcurrency,
    preparingDelay: Duration = ShareModel.preparingDelay,
    folderRoot: URL = ShareBatchFolder.defaultRoot,
    runInBackground: @escaping BackgroundRunner = { try await BackgroundExecution.run(named: $0, operation: $1) },
    thumbnail: @escaping ShareModel.Thumbnail = { _, _ in nil },
    freeSpace: @escaping FreeSpace = BatchShareModel.availableSpace,
    strip: ShareModel.Strip? = nil,
    stripVideo: ShareModel.Strip? = nil
  ) {
    source = ShareFileSource(store: store, videos: videos, strip: strip, stripVideo: stripVideo)
    downloads = store.downloads
    videoDownloads = videos?.downloads
    self.presenter = presenter
    self.originalConcurrency = max(originalConcurrency, 1)
    self.preparingDelay = preparingDelay
    self.folderRoot = folderRoot
    self.runInBackground = runInBackground
    self.thumbnail = thumbnail
    self.freeSpace = freeSpace
  }

  isolated deinit {
    folder?.remove()
  }

  /// Shares `requests` in order, or does nothing if a share is already under way. `onCompleted` runs if the user goes
  /// through with an activity in the share sheet, but not if they close it.
  func start(_ requests: [ShareModel.Request], onCompleted: @escaping () -> Void = {}) {
    guard phase == .idle, !requests.isEmpty else { return }
    self.requests = Array(requests.prefix(GridSelection.limit))
    states = Array(repeating: .waiting, count: self.requests.count)
    self.onCompleted = onCompleted
    leases = self.requests.map(source.lease)
    resumesOnActive = false
    dismissErrors()
    let first = self.requests[0]
    preview = Task { await thumbnail(first.image.id, first.project) }
    guard hasRoom() else { return }
    launch(showingModal: false)
  }

  /// Fetches the items that aren't ready again, keeping the ones that are.
  func retry() {
    guard case .failed = phase else { return }
    dismissErrors()
    guard hasRoom() else { return }
    launch(showingModal: true)
  }

  /// Stops waiting for the files. A download stops only if nothing else, such as a zoomed-in page, waits for it too.
  func cancel() {
    if case .presenting = phase { return }
    attempt = nil
    work?.cancel()
    work = nil
    reveal?.cancel()
    reveal = nil
    resumesOnActive = false
    dismissErrors()
    end()
  }

  func modalDidAppear() {
    isModalOnScreen = true
  }

  /// The modal has gone: present the share sheet if that is why it went or the files are ready, or stop if something
  /// else closed it.
  func modalDidDismiss() {
    isModalOnScreen = false
    switch phase {
    case .handingOff(let items): present(items)
    case .ready(let items) where isSceneActive: present(items)
    case .ready: break
    case .working, .failed: cancel()
    case .idle, .checking, .presenting: break
    }
  }

  // MARK: - Private

  private func dismissErrors() {
    for index in requests.indices {
      if let video = videoDownload(at: index) {
        video.dismissError()
      } else {
        downloads.download(for: requests[index].key).dismissError()
      }
    }
  }

  private func launch(showingModal: Bool) {
    let id = UUID()
    attempt = id
    wasInactiveDuringAttempt = !isSceneActive
    for index in states.indices where states[index].file == nil { states[index] = .waiting }
    phase = showingModal ? .working : .checking
    work = Task { await run(attempt: id) }
  }

  private func run(attempt id: UUID) async {
    if phase == .checking {
      var allCached = true
      for (index, request) in requests.enumerated() where states[index].file == nil {
        if await source.cached(request) == nil {
          allCached = false
          break
        }
      }
      guard attempt == id else { return }
      if allCached { revealWorking(after: preparingDelay, attempt: id) } else { phase = .working }
    }
    try? await runInBackground("Share items") { await self.fetchAll(attempt: id) }
    guard attempt == id else { return }
    reveal?.cancel()
    await settle(attempt: id)
  }

  private func revealWorking(after delay: Duration, attempt id: UUID) {
    reveal = Task { [weak self] in
      try? await Task.sleep(for: delay)
      guard !Task.isCancelled, let self, self.attempt == id, self.phase == .checking else { return }
      self.phase = .working
    }
  }

  /// Fetches every item that isn't ready, all videos at once and originals `originalConcurrency` at a time.
  private func fetchAll(attempt id: UUID) async {
    let missing = requests.indices.filter { states[$0].file == nil }
    var schedule = Schedule(originals: missing.filter { !requests[$0].sharesVideo }, limit: originalConcurrency)
    await withTaskGroup(of: (Int, Outcome).self) { group in
      for index in missing.filter({ requests[$0].sharesVideo }) + schedule.startable() {
        group.addTask { (index, await self.fetch(index, attempt: id)) }
      }
      while let (index, outcome) = await group.next() {
        guard attempt == id else {
          group.cancelAll()
          continue
        }
        let isVideo = requests[index].sharesVideo
        if !isVideo { schedule.finished() }
        switch record(outcome, at: index, requeued: schedule.requeued) {
        case .next:
          break
        case .requeue:
          if schedule.requeue(index, isVideo: isVideo) { group.addTask { (index, await self.fetch(index, attempt: id)) } }
        case .stop:
          schedule.stop()
          group.cancelAll()
        }
        for next in schedule.startable() {
          group.addTask { (next, await self.fetch(next, attempt: id)) }
        }
      }
    }
  }

  private func record(_ outcome: Outcome, at index: Int, requeued: Set<Int>) -> Step {
    switch outcome {
    case .done(let file):
      states[index] = .done(file, bytes: Self.size(of: file))
    case .fetchFailed(.busy) where !requeued.contains(index):
      states[index] = .waiting
      return .requeue
    case .fetchFailed(let error), .prepareFailed(let error):
      states[index] = .failed(error)
      if case .fetchFailed = outcome, Self.stopsBatch(error) { return .stop }
    case .cutOff:
      states[index] = .waiting
    }
    return .next
  }

  private func fetch(_ index: Int, attempt id: UUID) async -> Outcome {
    guard attempt == id, requests.indices.contains(index), !Task.isCancelled else { return .cutOff }
    states[index] = .fetching
    return await source.outcome(for: requests[index]) { [weak self] in
      guard let self, self.attempt == id else { return }
      self.states[index] = .preparing
    }
  }

  private func settle(attempt id: UUID) async {
    let missing = requests.indices.filter { states[$0].file == nil }
    guard missing.isEmpty else {
      settleMissing(missing)
      return
    }
    let files = states.compactMap(\.file)
    let folder = ShareBatchFolder(root: folderRoot)
    let urls: [URL]
    do {
      urls = try folder.add(files)
    } catch {
      folder.remove()
      phase = .failed(Failure(error: error, missing: files.count, total: files.count, stopsBatch: true))
      return
    }
    self.folder = folder
    for lease in leases { lease.end() }
    leases = []
    let icon = await previewImage()
    guard attempt == id else { return }
    let items = zip(files, urls).map { file, url in
      ShareItem(
        file: OriginalFile(url: url, filename: url.lastPathComponent, isPoster: file.isPoster),
        title: url.lastPathComponent,
        icon: icon
      )
    }
    if !isSceneActive {
      phase = .ready(items)
    } else if phase == .checking || !isModalOnScreen {
      present(items)
    } else {
      phase = .handingOff(items)
    }
  }

  /// All or nothing: fails the batch, unless every missing item was cut off by the app leaving the foreground, in
  /// which case they start again now or when the app returns.
  private func settleMissing(_ missing: [Int]) {
    let errors = missing.compactMap { states[$0].error }
    let wasAway = wasInactiveDuringAttempt || !isSceneActive
    if wasAway, errors.allSatisfy(\.isConnectivityProblem) {
      for index in missing { states[index] = .waiting }
      dismissErrors()
      if isSceneActive {
        launch(showingModal: true)
      } else {
        attempt = nil
        phase = .working
        resumesOnActive = true
      }
      return
    }
    let error = errors.first(where: Self.stopsBatch) ?? errors.first ?? .unreachable(.networkConnectionLost)
    phase = .failed(
      Failure(error: error, missing: missing.count, total: requests.count, stopsBatch: Self.stopsBatch(error))
    )
  }

  private func sceneActivityChanged() {
    if !isSceneActive {
      if phase == .working || phase == .checking { wasInactiveDuringAttempt = true }
      return
    }
    if case .ready(let items) = phase {
      if isModalOnScreen { phase = .handingOff(items) } else { present(items) }
    } else if resumesOnActive {
      resumesOnActive = false
      launch(showingModal: true)
    }
  }

  private func present(_ items: [ShareItem]) {
    phase = .presenting(items)
    let title = Self.sheetTitle(
      images: requests.count { !$0.sharesVideo },
      videos: requests.count(where: \.sharesVideo)
    )
    presenter.present(items, title: title) { [weak self] completed in
      guard let self, case .presenting(let shown) = self.phase, shown == items else { return }
      let onCompleted = self.onCompleted
      self.end()
      if completed { onCompleted?() }
    }
  }

  /// Back to idle: the clones are deleted and the leases end.
  private func end() {
    folder?.remove()
    folder = nil
    for lease in leases { lease.end() }
    leases = []
    preview?.cancel()
    preview = nil
    work = nil
    onCompleted = nil
    requests = []
    states = []
    phase = .idle
  }

  private nonisolated static func size(of file: OriginalFile) -> Int64 {
    let size = try? file.url.resourceValues(forKeys: [.fileSizeKey]).fileSize
    return Int64(size ?? 0)
  }
}

extension BatchShareModel {
  /// Fails the batch when the device is too full for the files and their stripped copies.
  private func hasRoom() -> Bool {
    guard let space = freeSpace(), space < Self.requiredFreeSpace else { return true }
    let error = GalleryError.storageFailure("There isn't enough free space on this device to share these files.")
    phase = .failed(Failure(error: error, missing: requests.count - doneCount, total: requests.count, stopsBatch: true))
    return false
  }

  private func previewImage() async -> UIImage? {
    guard let preview else { return nil }
    let wait = ShareModel.iconWait
    let timeout = Task {
      try? await Task.sleep(for: wait)
      preview.cancel()
    }
    defer { timeout.cancel() }
    return await preview.value
  }
}
