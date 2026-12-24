import Foundation
import Synchronization

/// Full-resolution originals for one server: disk first, then the Mac.
///
/// Concurrent requests for the same image share one download, which is cancelled only when its last waiter is
/// cancelled. A cancelled waiter returns at once, without waiting for the shared download. When the Mac is busy the
/// download is retried up to `maxRetries` times, after the server's Retry-After capped at `maxRetryDelay`.
///
/// Trimming never removes an original that is downloading or held by a `FileLease`, such as one being shared.
actor OriginalStore {
  typealias Download = @Sendable (OriginalKey, URL, @escaping @Sendable (Double) -> Void) async throws -> OriginalFile
  typealias Sleep = @Sendable (Duration) async throws -> Void

  static let maxRetries = 3
  static let maxRetryDelay: Duration = .seconds(10)
  static let defaultRetryDelay: Duration = .seconds(2)

  /// What a download needs, gathered so it can run off the actor.
  fileprivate nonisolated struct Fetcher: Sendable {
    let cache: OriginalCache
    let downloads: OriginalDownloads
    let download: Download
    let sleep: Sleep
  }

  nonisolated let cache: OriginalCache
  nonisolated let downloads: OriginalDownloads
  nonisolated let leases = FileLeases()
  private let fetcher: Fetcher

  private typealias Waiter = CheckedContinuation<OriginalFile, any Error>

  private struct Flight {
    let id: UUID
    let task: Task<Void, Never>
    var waiters: [UUID: Waiter]
  }

  private var flights: [OriginalKey: Flight] = [:]

  init(
    cache: OriginalCache,
    downloads: OriginalDownloads = OriginalDownloads(),
    sleep: @escaping Sleep = { try await Task.sleep(for: $0) },
    download: @escaping Download
  ) {
    self.cache = cache
    self.downloads = downloads
    fetcher = Fetcher(cache: cache, downloads: downloads, download: download, sleep: sleep)
  }

  init(client: GalleryClient, directory: URL) {
    self.init(cache: OriginalCache(directory: directory)) { key, folder, progress in
      try await client.downloadOriginal(key.image, in: key.project, into: folder, progress: progress)
    }
  }

  /// The original, downloading it unless it is already cached.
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

  /// The original if it is already on disk, without asking the Mac. Marks its `OriginalDownload` ready.
  func cachedFile(for image: ImageID, in project: ProjectID) async -> OriginalFile? {
    await cachedFile(for: OriginalKey(project: project, image: image))
  }

  func trimCache(toBytes limit: Int = OriginalCache.defaultLimit) async {
    await cache.trim(toBytes: limit, keeping: Set(flights.keys).union(leases.heldKeys))
  }

  /// How many callers share the download in flight for the image; 0 when there is none.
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

  /// Publishes the outcome even for a flight that every waiter has left: it may have marked itself downloading after
  /// `leave` published its cancellation.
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

extension OriginalStore.Fetcher {
  @concurrent func fetch(_ key: OriginalKey, flight: UUID) async throws -> OriginalFile {
    var retries = 0
    while true {
      try Task.checkCancellation()
      let staging = cache.makeStagingFolder()
      defer { try? FileManager.default.removeItem(at: staging) }
      do {
        await downloads.begin(key, flight: flight)
        let throttle = ProgressThrottle()
        let file = try await download(key, staging) { fraction in
          guard throttle.shouldReport(fraction) else { return }
          Task { @MainActor in downloads.progress(key, flight: flight, fraction: fraction) }
        }
        return try cache.install(file, stagedIn: staging, for: key)
      } catch GalleryError.busy(let retryAfter) where retries < OriginalStore.maxRetries {
        retries += 1
        let delay = min(retryAfter ?? OriginalStore.defaultRetryDelay, OriginalStore.maxRetryDelay)
        await downloads.waitToRetry(key, flight: flight, attempt: retries, delay: delay)
        try await sleep(delay)
      }
    }
  }
}

/// Passes on progress only when it has moved by at least a percent, so a large download doesn't flood the main actor.
nonisolated final class ProgressThrottle: Sendable {
  private let last = Mutex<Double>(-1)

  func shouldReport(_ fraction: Double) -> Bool {
    last.withLock { last in
      guard fraction >= 1 || fraction - last >= 0.01 else { return false }
      last = fraction
      return true
    }
  }
}
