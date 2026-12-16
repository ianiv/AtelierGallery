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

  /// Counts fetches; each fetch waits for `delay` so concurrent requests overlap.
  private final class Fetcher: Sendable {
    let count = Mutex(0)
    let cancelled = Mutex(false)
    let delay: Duration

    init(delay: Duration = .milliseconds(200)) {
      self.delay = delay
    }

    func fetch(_ key: ThumbnailKey) async throws -> Data {
      count.withLock { $0 += 1 }
      do {
        try await Task.sleep(for: delay)
      } catch {
        cancelled.withLock { $0 = true }
        throw error
      }
      return ThumbnailPipelineTests.jpeg
    }
  }

  private func makePipeline(_ fetcher: Fetcher) -> ThumbnailPipeline {
    ThumbnailPipeline(disk: disk) { try await fetcher.fetch($0) }
  }

  @Test func concurrentRequestsShareOneFetch() async throws {
    let fetcher = Fetcher()
    let pipeline = makePipeline(fetcher)
    async let first = pipeline.image(for: key, maxPixel: 64)
    async let second = pipeline.image(for: key, maxPixel: 64)
    let images = try await [first, second]
    #expect(images.allSatisfy { $0.size.width == 64 })
    #expect(fetcher.count.withLock { $0 } == 1)
  }

  @Test func memoryHitAfterLoad() async throws {
    let fetcher = Fetcher(delay: .zero)
    let pipeline = makePipeline(fetcher)
    #expect(pipeline.cached(key, maxPixel: 64) == nil)
    _ = try await pipeline.image(for: key, maxPixel: 64)
    #expect(pipeline.cached(key, maxPixel: 64) != nil)
    _ = try await pipeline.image(for: key, maxPixel: 60)
    #expect(fetcher.count.withLock { $0 } == 1)
  }

  @Test func diskHitSkipsTheNetwork() async throws {
    await disk.store(Self.jpeg, for: key)
    let fetcher = Fetcher(delay: .zero)
    let image = try await makePipeline(fetcher).image(for: key, maxPixel: 32)
    #expect(image.size == CGSize(width: 64, height: 48))
    #expect(fetcher.count.withLock { $0 } == 0)
  }

  @Test func networkLoadsAreWrittenToDisk() async throws {
    _ = try await makePipeline(Fetcher(delay: .zero)).image(for: key, maxPixel: 64)
    #expect(await disk.data(for: key) == Self.jpeg)
  }

  @Test func cancellingTheOnlyWaiterCancelsTheFetch() async throws {
    let fetcher = Fetcher(delay: .seconds(5))
    let pipeline = makePipeline(fetcher)
    let task = Task { try await pipeline.image(for: key, maxPixel: 64) }
    try await Task.sleep(for: .milliseconds(100))
    task.cancel()
    let result = await task.result
    #expect(throws: CancellationError.self) { try result.get() }
    try await Task.sleep(for: .milliseconds(100))
    #expect(fetcher.cancelled.withLock { $0 })
  }

  @Test func cancellingOneOfTwoWaitersKeepsTheFetch() async throws {
    let fetcher = Fetcher(delay: .milliseconds(400))
    let pipeline = makePipeline(fetcher)
    let cancelled = Task { try await pipeline.image(for: key, maxPixel: 64) }
    let kept = Task { try await pipeline.image(for: key, maxPixel: 64) }
    try await Task.sleep(for: .milliseconds(100))
    cancelled.cancel()
    _ = try await kept.value
    #expect(!fetcher.cancelled.withLock { $0 })
    #expect(fetcher.count.withLock { $0 } == 1)
  }

  @Test func undecodableDataIsAnInvalidResponse() async {
    let pipeline = ThumbnailPipeline(disk: disk) { _ in Data("not a jpeg".utf8) }
    await #expect(throws: GalleryError.invalidResponse("The thumbnail couldn't be decoded.")) {
      _ = try await pipeline.image(for: key, maxPixel: 64)
    }
    #expect(await disk.data(for: key) == nil)
  }

  @Test func prefetchWarmsMemory() async throws {
    let fetcher = Fetcher(delay: .zero)
    let pipeline = makePipeline(fetcher)
    let keys = (1...5).map { ThumbnailKey(serverID: key.serverID, project: key.project, image: ImageID("\($0)"), size: .small) }
    await pipeline.prefetch(keys, maxPixel: 64)
    for _ in 0..<50 where keys.contains(where: { pipeline.cached($0, maxPixel: 64) == nil }) {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(keys.allSatisfy { pipeline.cached($0, maxPixel: 64) != nil })
    #expect(fetcher.count.withLock { $0 } == 5)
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
