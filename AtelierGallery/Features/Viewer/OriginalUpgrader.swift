import SwiftUI
import UIKit

/// Supplies a sharper image once the viewer has been zoomed in far enough, for long enough, to show the difference.
nonisolated protocol OriginalUpgrader: Sendable {
  /// The original, downsampled so its longer side is at most `maxPixel`, or nil to keep the large thumbnail.
  ///
  /// Call `progress` with the fraction done, from 0 to 1; the page shows a ring from the first call until this returns.
  /// The viewer cancels the call when the user pages to another image or leaves the viewer.
  func originalImage(
    for image: GalleryImage,
    in project: ProjectID,
    maxPixel: Int,
    progress: @escaping @MainActor @Sendable (Double) -> Void
  ) async throws -> UIImage?
}

/// Keeps the large thumbnail.
nonisolated struct NoOriginalUpgrade: OriginalUpgrader {
  func originalImage(
    for image: GalleryImage,
    in project: ProjectID,
    maxPixel: Int,
    progress: @escaping @MainActor @Sendable (Double) -> Void
  ) async throws -> UIImage? {
    nil
  }
}

extension EnvironmentValues {
  @Entry var originalUpgrader: any OriginalUpgrader = NoOriginalUpgrade()
}
