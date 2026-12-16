import Foundation
import Synchronization
import Testing
import UIKit

@testable import AtelierGallery

struct ThumbnailPipelineTests {
  private let disk = DiskCache(directory: FileManager.default.temporaryDirectory.appending(component: UUID().uuidString))
  private let key = ThumbnailKey(serverID: UUID(), project: ProjectID("eA"), image: ImageID("1"), size: .small)

  private static let jpeg: Data = {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 48), format: format).image { context in
      UIColor.systemTeal.setFill()
      context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
    }
    return image.jpegData(compressionQuality: 0.8)!
  }()

  /// Returns once `count` callers share the load for `key`.
  private func waitForWaiters(_ count: Int, on pipeline: ThumbnailPipeline, key: ThumbnailKey) async {
    while await pipeline.waiterCount(for: key, maxPixel: 64) != count {
      await Task.yield()
    }
  }

  private func makePipeline(_ fetcher: Fetcher) -> ThumbnailPipeline {
    ThumbnailPipeline(disk: disk) { try await fetcher.fetch($0) }
  }

  @Test func concurrentRequestsShareOneFetch() async throws {
    let fetcher = Fetcher(open: false, data: Self.jpeg)
    let pipeline = makePipeline(fetcher)
    async let first = pipeline.image(for: key, maxPixel: 64)
    async let second = pipeline.image(for: key, maxPixel: 64)
    await waitForWaiters(2, on: pipeline, key: key)
    fetcher.open()
    let images = try await [first, second]
    #expect(images.allSatisfy { $0.size.width == 64 })
    #expect(fetcher.stats.started == 1)
  }

  @Test func memoryHitAfterLoad() async throws {
    let fetcher = Fetcher(data: Self.jpeg)
    let pipeline = makePipeline(fetcher)
    #expect(pipeline.cached(key, maxPixel: 64) == nil)
    _ = try await pipeline.image(for: key, maxPixel: 64)
    #expect(pipeline.cached(key, maxPixel: 64) != nil)
    _ = try await pipeline.image(for: key, maxPixel: 60)
    #expect(fetcher.stats.started == 1)
  }

  @Test func diskHitSkipsTheNetwork() async throws {
    await disk.store(Self.jpeg, for: key)
    let fetcher = Fetcher(data: Self.jpeg)
    let image = try await makePipeline(fetcher).image(for: key, maxPixel: 32)
    #expect(image.size == CGSize(width: 64, height: 48))
    #expect(fetcher.stats.started == 0)
  }

  @Test func networkLoadsAreWrittenToDisk() async throws {
    _ = try await makePipeline(Fetcher(data: Self.jpeg)).image(for: key, maxPixel: 64)
    #expect(await disk.data(for: key) == Self.jpeg)
  }

  @Test func cancellingTheOnlyWaiterCancelsTheFetch() async throws {
    let fetcher = Fetcher(open: false, data: Self.jpeg)
    let pipeline = makePipeline(fetcher)
    let task = Task { try await pipeline.image(for: key, maxPixel: 64) }
    await fetcher.wait { $0.inFlight == 1 }
    task.cancel()
    let result = await task.result
    #expect(throws: CancellationError.self) { try result.get() }
    await fetcher.wait { $0.cancelled == 1 }
    #expect(await pipeline.waiterCount(for: key, maxPixel: 64) == 0)
  }

  @Test func cancellingOneOfTwoWaitersKeepsTheFetch() async throws {
    let fetcher = Fetcher(open: false, data: Self.jpeg)
    let pipeline = makePipeline(fetcher)
    let cancelled = Task { try await pipeline.image(for: key, maxPixel: 64) }
    let kept = Task { try await pipeline.image(for: key, maxPixel: 64) }
    await waitForWaiters(2, on: pipeline, key: key)
    cancelled.cancel()
    await waitForWaiters(1, on: pipeline, key: key)
    fetcher.open()
    _ = try await kept.value
    let result = await cancelled.result
    #expect(throws: CancellationError.self) { try result.get() }
    #expect(fetcher.stats.cancelled == 0)
    #expect(fetcher.stats.started == 1)
  }

  @Test func undecodableDataIsAnInvalidResponse() async {
    let pipeline = ThumbnailPipeline(disk: disk) { _ in Data("not a jpeg".utf8) }
    await #expect(throws: GalleryError.invalidResponse("The thumbnail couldn't be decoded.")) {
      _ = try await pipeline.image(for: key, maxPixel: 64)
    }
    #expect(await disk.data(for: key) == nil)
  }

  @Test func prefetchWarmsMemoryThreeAtATime() async throws {
    let fetcher = Fetcher(open: false, data: Self.jpeg)
    let pipeline = makePipeline(fetcher)
    let keys = (1...5).map { ThumbnailKey(serverID: key.serverID, project: key.project, image: ImageID("\($0)"), size: .small) }
    await pipeline.prefetch(keys, maxPixel: 64)
    await fetcher.wait { $0.inFlight == ThumbnailPipeline.maxConcurrentPrefetches }
    fetcher.open()
    await fetcher.wait { $0.started == keys.count && $0.inFlight == 0 }
    for key in keys {
      _ = try await pipeline.image(for: key, maxPixel: 64)
    }
    #expect(keys.allSatisfy { pipeline.cached($0, maxPixel: 64) != nil })
    #expect(fetcher.stats.started == keys.count)
    #expect(fetcher.stats.maxInFlight == ThumbnailPipeline.maxConcurrentPrefetches)
  }

  @Test func diskTrimRemovesOldestFirst() async throws {
    let keys = (1...3).map { ThumbnailKey(serverID: key.serverID, project: key.project, image: ImageID("\($0)"), size: .large) }
    for (offset, key) in keys.enumerated() {
      await disk.store(Data(repeating: 1, count: 10_000), for: key)
      let date = Date(timeIntervalSinceNow: Double(offset - 10) * 60)
      try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: disk.fileURL(for: key).path())
    }
    await disk.trim(toBytes: 25_000)
    #expect(await disk.data(for: keys[0]) == nil)
    #expect(await disk.data(for: keys[2]) != nil)
  }

  @Test func sizeChoiceFollowsThePixelBudget() {
    #expect(ThumbnailKey.size(forPixels: 300) == .small)
    #expect(ThumbnailKey.size(forPixels: 400) == .small)
    #expect(ThumbnailKey.size(forPixels: 401) == .large)
    #expect(PixelBucket.bucket(for: 200) == 256)
    #expect(PixelBucket.bucket(for: 9_000) == 4096)
  }
}

/// Counts fetches. While closed, each fetch blocks until `open()` or until it is cancelled.
private final class Fetcher: Sendable {
  private let data: Data

  struct Stats {
    var started = 0
    var inFlight = 0
    var maxInFlight = 0
    var cancelled = 0
  }

  private struct Watcher {
    let isSatisfied: @Sendable (Stats) -> Bool
    let continuation: CheckedContinuation<Void, Never>
  }

  private struct State {
    var stats = Stats()
    var isOpen: Bool
    var blocked: [UUID: CheckedContinuation<Void, Never>] = [:]
    var watchers: [Watcher] = []
  }

  private let state: Mutex<State>

  init(open: Bool = true, data: Data) {
    self.data = data
    state = Mutex(State(isOpen: open))
  }

  var stats: Stats { state.withLock { $0.stats } }

  func open() {
    let blocked = state.withLock { state in
      state.isOpen = true
      defer { state.blocked = [:] }
      return Array(state.blocked.values)
    }
    for continuation in blocked { continuation.resume() }
  }

  /// Returns once `predicate` holds for the fetch counts.
  func wait(until predicate: @escaping @Sendable (Stats) -> Bool) async {
    await withCheckedContinuation { continuation in
      let isSatisfied = state.withLock { state in
        if predicate(state.stats) { return true }
        state.watchers.append(Watcher(isSatisfied: predicate, continuation: continuation))
        return false
      }
      if isSatisfied { continuation.resume() }
    }
  }

  func fetch(_ key: ThumbnailKey) async throws -> Data {
    update { stats in
      stats.started += 1
      stats.inFlight += 1
      stats.maxInFlight = max(stats.maxInFlight, stats.inFlight)
    }
    defer { update { $0.inFlight -= 1 } }
    await waitUntilOpen()
    if Task.isCancelled {
      update { $0.cancelled += 1 }
      throw CancellationError()
    }
    return data
  }

  private func waitUntilOpen() async {
    let id = UUID()
    await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        let isFree = state.withLock { state in
          if state.isOpen || Task.isCancelled { return true }
          state.blocked[id] = continuation
          return false
        }
        if isFree { continuation.resume() }
      }
    } onCancel: {
      state.withLock { $0.blocked.removeValue(forKey: id) }?.resume()
    }
  }

  private func update(_ change: (inout Stats) -> Void) {
    let ready = state.withLock { state in
      change(&state.stats)
      let stats = state.stats
      let ready = state.watchers.filter { $0.isSatisfied(stats) }
      state.watchers.removeAll { $0.isSatisfied(stats) }
      return ready.map(\.continuation)
    }
    for continuation in ready { continuation.resume() }
  }
}
