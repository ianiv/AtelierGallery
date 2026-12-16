import Foundation
import UIKit

/// Memory, then disk, then network for thumbnails. Concurrent requests for the same key and pixel bucket share
/// one load, which is cancelled only when its last waiter is cancelled.
actor ThumbnailPipeline {
  typealias Fetch = @Sendable (ThumbnailKey) async throws -> Data

  static let maxConcurrentPrefetches = 3

  nonisolated let memory: ImageMemoryCache
  private let disk: DiskCache
  private let fetch: Fetch

  private struct FlightKey: Hashable {
    let key: ThumbnailKey
    let bucket: Int
  }

  private struct Flight {
    let id: UUID
    let task: Task<UIImage, any Error>
    var waiters: Int
  }

  private struct PrefetchRequest {
    let key: ThumbnailKey
    let maxPixel: Int
  }

  private var flights: [FlightKey: Flight] = [:]
  private var prefetchQueue: [PrefetchRequest] = []
  private var runningPrefetches = 0

  init(memory: ImageMemoryCache = ImageMemoryCache(), disk: DiskCache, fetch: @escaping Fetch) {
    self.memory = memory
    self.disk = disk
    self.fetch = fetch
  }

  init(client: GalleryClient, disk: DiskCache, memory: ImageMemoryCache = ImageMemoryCache()) {
    self.init(memory: memory, disk: disk) { key in
      try await client.thumbnailData(key.image, in: key.project, size: key.size)
    }
  }

  /// A synchronous memory lookup, for seeding a view's first frame without a flash of placeholder.
  nonisolated func cached(_ key: ThumbnailKey, maxPixel: Int) -> UIImage? {
    memory.image(for: key, maxPixel: maxPixel)
  }

  func image(for key: ThumbnailKey, maxPixel: Int) async throws -> UIImage {
    if let image = memory.image(for: key, maxPixel: maxPixel) { return image }
    let flightKey = FlightKey(key: key, bucket: PixelBucket.bucket(for: maxPixel))
    let flight: Flight
    if var existing = flights[flightKey] {
      existing.waiters += 1
      flights[flightKey] = existing
      flight = existing
    } else {
      flight = startFlight(flightKey)
      flights[flightKey] = flight
    }
    let id = flight.id
    let image = try await withTaskCancellationHandler {
      try await flight.task.value
    } onCancel: {
      Task { await self.leave(flightKey, id: id) }
    }
    try Task.checkCancellation()
    return image
  }

  /// Replaces any prefetches not yet started with `keys`, loading at most three at a time at utility priority.
  func prefetch(_ keys: [ThumbnailKey], maxPixel: Int) {
    prefetchQueue = keys.filter { memory.image(for: $0, maxPixel: maxPixel) == nil }
      .map { PrefetchRequest(key: $0, maxPixel: maxPixel) }
    pumpPrefetches()
  }

  func cancelPrefetches() {
    prefetchQueue.removeAll()
  }

  func trimDiskCache(toBytes limit: Int = DiskCache.defaultLimit) async {
    await disk.trim(toBytes: limit)
  }

  /// How many callers share the load in flight for `key` at `maxPixel`'s bucket; 0 when there is none.
  func waiterCount(for key: ThumbnailKey, maxPixel: Int) -> Int {
    flights[FlightKey(key: key, bucket: PixelBucket.bucket(for: maxPixel))]?.waiters ?? 0
  }

  // MARK: - Private

  private func startFlight(_ flightKey: FlightKey) -> Flight {
    let id = UUID()
    let task = Task<UIImage, any Error> { [disk, fetch, memory] in
      defer { self.land(flightKey, id: id) }
      let image = try await Self.load(flightKey.key, maxPixel: flightKey.bucket, disk: disk, fetch: fetch)
      memory.insert(image, for: flightKey.key, maxPixel: flightKey.bucket)
      return image
    }
    return Flight(id: id, task: task, waiters: 1)
  }

  private func land(_ flightKey: FlightKey, id: UUID) {
    if flights[flightKey]?.id == id { flights[flightKey] = nil }
  }

  private func leave(_ flightKey: FlightKey, id: UUID) {
    guard var flight = flights[flightKey], flight.id == id else { return }
    flight.waiters -= 1
    if flight.waiters <= 0 {
      flight.task.cancel()
      flights[flightKey] = nil
    } else {
      flights[flightKey] = flight
    }
  }

  @concurrent private static func load(
    _ key: ThumbnailKey,
    maxPixel: Int,
    disk: DiskCache,
    fetch: Fetch
  ) async throws -> UIImage {
    if let data = await disk.data(for: key), let image = try? await ImageDecoder.downsample(data, maxPixel: maxPixel) {
      return image
    }
    try Task.checkCancellation()
    let data = try await fetch(key)
    let image: UIImage
    do {
      image = try await ImageDecoder.downsample(data, maxPixel: maxPixel)
    } catch {
      throw GalleryError.invalidResponse("The thumbnail couldn't be decoded.")
    }
    await disk.store(data, for: key)
    return image
  }

  private func pumpPrefetches() {
    while runningPrefetches < Self.maxConcurrentPrefetches, !prefetchQueue.isEmpty {
      let request = prefetchQueue.removeFirst()
      runningPrefetches += 1
      Task(priority: .utility) {
        _ = try? await self.image(for: request.key, maxPixel: request.maxPixel)
        self.prefetchFinished()
      }
    }
  }

  private func prefetchFinished() {
    runningPrefetches -= 1
    pumpPrefetches()
  }
}
