import Testing
import UIKit

@testable import AtelierGallery

final class ProgressLog {
  var values: [Double] = []
}

@MainActor
struct OriginalUpgraderTests {
  private let image = FakeProject.image(0)
  private let project = ProjectID("TGlyYQ")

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
}
