import Testing
import UIKit

@testable import AtelierGallery

final class ProgressLog {
  var values: [Double] = []
}

@MainActor
struct OriginalUpgraderTests {
  private let image = FakeProject.image(0)
  private let project = ProjectID("UG9ydHJhaXRz")

  @Test func noUpgradeKeepsTheThumbnailWithoutProgress() async throws {
    let log = ProgressLog()
    let original = try await NoOriginalUpgrade().originalImage(for: image, in: project, maxPixel: 3072) {
      log.values.append($0)
    }
    #expect(original == nil)
    #expect(log.values.isEmpty)
  }

  @Test func demoUpgradeReportsProgressUpToOne() async throws {
    let log = ProgressLog()
    let upgrader = DemoOriginalUpgrader(duration: .milliseconds(20))
    _ = try await upgrader.originalImage(for: image, in: project, maxPixel: 3072) { log.values.append($0) }
    #expect(log.values.count == 20)
    #expect(log.values == log.values.sorted())
    #expect(log.values.last == 1)
  }

  @Test func demoUpgradeStopsWhenCancelled() async {
    let log = ProgressLog()
    let upgrader = DemoOriginalUpgrader(duration: .seconds(60))
    let upgrade = Task {
      try await upgrader.originalImage(for: image, in: project, maxPixel: 3072) { log.values.append($0) }
    }
    upgrade.cancel()
    await #expect(throws: CancellationError.self) { try await upgrade.value }
    #expect(log.values.isEmpty)
  }

  @Test func storeUpgraderDecodesTheOriginalDownsampled() async throws {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let png = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 300), format: format).pngData { context in
      UIColor.systemPink.setFill()
      context.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
    }
    let server = FakeOriginals { try png.write(to: $0) }
    let upgrader = StoreOriginalUpgrader(store: makeStore(server))
    let original = try #require(try await upgrader.originalImage(for: image, in: project, maxPixel: 200) { _ in })
    #expect(original.size == CGSize(width: 200, height: 150))
    #expect(original.scale == 1)
  }

  @Test func storeUpgraderReportsAnUndecodableOriginal() async {
    let upgrader = StoreOriginalUpgrader(store: makeStore(FakeOriginals()))
    await #expect(throws: GalleryError.invalidResponse("The original couldn't be decoded.")) {
      _ = try await upgrader.originalImage(for: image, in: project, maxPixel: 200) { _ in }
    }
  }

  private func makeStore(_ server: FakeOriginals) -> OriginalStore {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    return OriginalStore(cache: OriginalCache(directory: directory)) { key, folder, progress in
      try await server.download(key, into: folder, progress: progress)
    }
  }
}
