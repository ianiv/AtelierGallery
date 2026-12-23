import Foundation
import Synchronization

/// Video files for one server: disk first, then the Mac.
///
/// The Mac encodes a video on the first request for it and answers 202 until the file is ready, or 503 while it is too
/// busy to start, so the store asks again after each Retry-After, clamped to `pollInterval`, for up to
/// `maxPreparingWait` in all. Concurrent requests for the same video share one download, which is cancelled only when
/// its last waiter is cancelled; a cancelled waiter returns at once.
///
/// Trimming never removes a video that is downloading or held by a `VideoLease`, such as one playing or being shared.
actor VideoStore {
  typealias Fetch =
    @Sendable (OriginalKey, URL, @escaping @Sendable (Double) -> Void) async throws -> VideoResponse

  static let pollInterval: ClosedRange<Duration> = .seconds(1)...(.seconds(5))
  static let maxPreparingWait: Duration = .seconds(600)

  /// A clock's sleep and its idea of elapsed time, so tests can drive polling with a manual clock.
  nonisolated struct Timing: Sendable {
    let sleep: @Sendable (Duration) async throws -> Void
    /// Starts a stopwatch: the returned function says how long it has run.
    let stopwatch: @Sendable () -> @Sendable () -> Duration

    init(
      sleep: @escaping @Sendable (Duration) async throws -> Void,
      stopwatch: @escaping @Sendable () -> @Sendable () -> Duration
    ) {
      self.sleep = sleep
      self.stopwatch = stopwatch
    }

    init<C: Clock<Duration> & Sendable>(clock: C) where C.Instant: Sendable {
      sleep = { try await clock.sleep(for: $0) }
      stopwatch = {
        let start = clock.now
        return { start.duration(to: clock.now) }
      }
    }

    static var continuous: Timing { Timing(clock: ContinuousClock()) }
  }

  fileprivate nonisolated struct Fetcher: Sendable {
    let cache: VideoCache
    let downloads: VideoDownloads
    let fetch: Fetch
    let timing: Timing
  }

  nonisolated let cache: VideoCache
  nonisolated let downloads: VideoDownloads
  nonisolated let leases = VideoLeases()
  private let fetcher: Fetcher

  private typealias Waiter = CheckedContinuation<OriginalFile, any Error>

  private struct Flight {
    let id: UUID
    let task: Task<Void, Never>
    var waiters: [UUID: Waiter]
  }

  private var flights: [OriginalKey: Flight] = [:]

  init(
    cache: VideoCache,
    downloads: VideoDownloads = VideoDownloads(),
    timing: Timing = .continuous,
    fetch: @escaping Fetch
  ) {
    self.cache = cache
    self.downloads = downloads
    fetcher = Fetcher(cache: cache, downloads: downloads, fetch: fetch, timing: timing)
  }

  init(client: GalleryClient, directory: URL) {
    self.init(cache: VideoCache(directory: directory)) { key, folder, progress in
      try await client.video(key.image, in: key.project, into: folder, progress: progress)
    }
  }

  /// The video's file, waiting for the Mac to prepare it and downloading it unless it is already cached.
  func file(for image: ImageID, in project: ProjectID) async throws -> OriginalFile {
    let key = OriginalKey(project: project, image: image)
    if flights[key] == nil, let cached = await cachedFile(for: key) { return cached }
    let waiter = UUID()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: Waiter) in
        if Task.isCancelled {
          continuation.resume(throwing: CancellationError())
        } else {
          join(key, waiter: waiter, continuation: continuation)
        }
      }
    } onCancel: {
      Task { await self.leave(key, waiter: waiter) }
    }
  }

  /// The video if it is already on disk, without asking the Mac. Marks its `VideoDownload` ready.
  func cachedFile(for image: ImageID, in project: ProjectID) async -> OriginalFile? {
    await cachedFile(for: OriginalKey(project: project, image: image))
  }

  func trimCache(toBytes limit: Int = VideoCache.defaultLimit) async {
    await cache.trim(toBytes: limit, keeping: Set(flights.keys).union(leases.heldKeys))
  }

  /// How many callers share the download in flight for the video; 0 when there is none.
  func waiterCount(for image: ImageID, in project: ProjectID) -> Int {
    flights[OriginalKey(project: project, image: image)]?.waiters.count ?? 0
  }

  // MARK: - Private

  private func cachedFile(for key: OriginalKey) async -> OriginalFile? {
    guard let file = cache.file(for: key) else { return nil }
    await downloads.finish(key, flight: nil, with: .success(file))
    return file
  }

  private func join(_ key: OriginalKey, waiter: UUID, continuation: Waiter) {
    if var flight = flights[key] {
      flight.waiters[waiter] = continuation
      flights[key] = flight
      return
    }
    let id = UUID()
    let task = Task { [fetcher] in
      let result: Result<OriginalFile, any Error>
      do {
        result = .success(try await fetcher.fetch(key, flight: id))
      } catch {
        result = .failure(error)
      }
      await self.land(key, flight: id, result: result)
    }
    flights[key] = Flight(id: id, task: task, waiters: [waiter: continuation])
  }

  private func leave(_ key: OriginalKey, waiter: UUID) async {
    guard var flight = flights[key], let continuation = flight.waiters.removeValue(forKey: waiter) else { return }
    continuation.resume(throwing: CancellationError())
    if flight.waiters.isEmpty {
      flight.task.cancel()
      flights[key] = nil
      await downloads.finish(key, flight: flight.id, with: nil)
    } else {
      flights[key] = flight
    }
  }

  private func land(_ key: OriginalKey, flight id: UUID, result: Result<OriginalFile, any Error>) async {
    let outcome: Result<OriginalFile, GalleryError>? =
      switch result {
      case .success(let file): .success(file)
      case .failure(let error as GalleryError): .failure(error)
      case .failure(is CancellationError): nil
      case .failure(let error): .failure(.invalidResponse(error.localizedDescription))
      }
    await downloads.finish(key, flight: id, with: outcome)
    guard let flight = flights[key], flight.id == id else { return }
    flights[key] = nil
    for continuation in flight.waiters.values {
      switch outcome {
      case .success(let file): continuation.resume(returning: file)
      case .failure(let error): continuation.resume(throwing: error)
      case nil: continuation.resume(throwing: CancellationError())
      }
    }
  }
}

extension VideoStore.Fetcher {
  @concurrent func fetch(_ key: OriginalKey, flight: UUID) async throws -> OriginalFile {
    let elapsed = timing.stopwatch()
    var busyAttempts = 0
    await downloads.begin(key, flight: flight)
    while true {
      try Task.checkCancellation()
      let staging = cache.makeStagingFolder()
      defer { try? FileManager.default.removeItem(at: staging) }
      do {
        let throttle = ProgressThrottle()
        let response = try await fetch(key, staging) { fraction in
          guard throttle.shouldReport(fraction) else { return }
          Task { @MainActor in downloads.progress(key, flight: flight, fraction: fraction) }
        }
        switch response {
        case .file(let file, _):
          return try cache.install(file, stagedIn: staging, for: key)
        case .notModified:
          guard let file = cache.file(for: key) else {
            throw GalleryError.invalidResponse("The Mac said the video hadn't changed, but it isn't on this device.")
          }
          return file
        case .preparing(let progress, let retryAfter):
          busyAttempts = 0
          let delay = Self.pollDelay(retryAfter)
          guard elapsed() + delay <= VideoStore.maxPreparingWait else { throw GalleryError.preparationTimedOut }
          await downloads.preparing(key, flight: flight, progress: progress)
          try await timing.sleep(delay)
        }
      } catch GalleryError.busy(let retryAfter) {
        let delay = Self.pollDelay(retryAfter)
        guard elapsed() + delay <= VideoStore.maxPreparingWait else { throw GalleryError.busy(retryAfter: retryAfter) }
        busyAttempts += 1
        await downloads.waitToRetry(key, flight: flight, attempt: busyAttempts, delay: delay)
        try await timing.sleep(delay)
        await downloads.preparing(key, flight: flight, progress: nil)
      }
    }
  }

  /// The server's Retry-After for a 202 or 503, or one second without one, kept to `VideoStore.pollInterval`.
  nonisolated static func pollDelay(_ retryAfter: Duration?) -> Duration {
    min(max(retryAfter ?? VideoStore.pollInterval.lowerBound, VideoStore.pollInterval.lowerBound), VideoStore.pollInterval.upperBound)
  }
}

/// The videos in use, such as the one playing and the one being shared, which trimming must leave alone.
nonisolated final class VideoLeases: Sendable {
  private let counts = Mutex<[OriginalKey: Int]>([:])

  /// Keeps `key`'s file until the lease ends.
  func hold(_ key: OriginalKey) -> VideoLease {
    counts.withLock { $0[key, default: 0] += 1 }
    return VideoLease(key: key, leases: self)
  }

  var heldKeys: Set<OriginalKey> {
    counts.withLock { Set($0.keys) }
  }

  fileprivate func release(_ key: OriginalKey) {
    counts.withLock { counts in
      let remaining = (counts[key] ?? 1) - 1
      counts[key] = remaining > 0 ? remaining : nil
    }
  }
}

/// One hold on a video's file. Ending it more than once, or letting it go, releases it once.
nonisolated final class VideoLease: Sendable {
  let key: OriginalKey
  private let leases: VideoLeases
  private let isHeld = Mutex(true)

  fileprivate init(key: OriginalKey, leases: VideoLeases) {
    self.key = key
    self.leases = leases
  }

  func end() {
    guard
      isHeld.withLock({ held in
        defer { held = false }; return held
      })
    else { return }
    leases.release(key)
  }

  deinit { end() }
}
