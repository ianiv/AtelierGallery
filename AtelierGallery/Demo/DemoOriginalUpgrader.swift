#if DEBUG
import UIKit

/// Reports steady progress for `duration`, then keeps the large thumbnail, to show the upgrade ring without a Mac.
nonisolated struct DemoOriginalUpgrader: OriginalUpgrader {
  let duration: Duration

  func originalImage(
    for image: GalleryImage,
    in project: ProjectID,
    maxPixel: Int,
    progress: @escaping @MainActor @Sendable (Double) -> Void
  ) async throws -> UIImage? {
    let steps = 20
    for step in 1...steps {
      try await Task.sleep(for: duration / steps)
      await progress(Double(step) / Double(steps))
    }
    return nil
  }
}
#endif
