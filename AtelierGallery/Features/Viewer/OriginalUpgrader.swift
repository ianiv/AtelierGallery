import SwiftUI
import UIKit

/// Supplies a sharper image once the viewer has been zoomed in far enough, for long enough, to show the difference.
nonisolated protocol OriginalUpgrader: Sendable {
  /// The original, downsampled so its longer side is at most `maxPixel`, or nil to keep the large thumbnail.
  /// Cancelled if the user pages away first.
  func originalImage(for image: GalleryImage, in project: ProjectID, maxPixel: Int) async throws -> UIImage?
}

/// Keeps the large thumbnail.
nonisolated struct NoOriginalUpgrade: OriginalUpgrader {
  func originalImage(for image: GalleryImage, in project: ProjectID, maxPixel: Int) async throws -> UIImage? {
    nil
  }
}

extension EnvironmentValues {
  @Entry var originalUpgrader: any OriginalUpgrader = NoOriginalUpgrade()
}
