import SwiftUI

/// Shares the current image's original PNG, or a video's file (its poster frame when the Mac doesn't serve videos),
/// through `ShareModel`. A long press offers to share once with the opposite of the "Remove Metadata When Sharing"
/// setting.
struct ShareControl: View {
  let image: GalleryImage
  let project: ProjectID
  let share: ShareModel
  let sharesVideo: Bool

  @AppStorage(ShareSettings.removesMetadataKey) private var removesMetadata = ShareSettings.removesMetadataDefault

  var body: some View {
    Button(Self.title(for: image, sharesVideo: sharesVideo), systemImage: "square.and.arrow.up") {
      share.start(image, in: project, removingMetadata: removesMetadata, asVideo: sharesVideo)
    }
    .disabled(!share.isIdle)
    .background(ShareAnchor(presenter: share.presenter))
    .contextMenu {
      Button(
        Self.alternateTitle(for: image, sharesVideo: sharesVideo, removesMetadata: removesMetadata),
        systemImage: "square.and.arrow.up"
      ) {
        share.start(image, in: project, removingMetadata: !removesMetadata, asVideo: sharesVideo)
      }
      .accessibilityIdentifier("viewer.shareAlternate")
    }
    .accessibilityIdentifier("viewer.share")
  }

  static func title(for image: GalleryImage, sharesVideo: Bool) -> String {
    guard image.isVideo else { return "Share" }
    return sharesVideo ? "Share Video" : "Share Poster Frame"
  }

  /// The context menu's one-off choice: the opposite of the setting.
  static func alternateTitle(for image: GalleryImage, sharesVideo: Bool, removesMetadata: Bool) -> String {
    let subject = title(for: image, sharesVideo: sharesVideo)
    return removesMetadata ? "\(subject) with Metadata" : "\(subject) without Metadata"
  }
}

/// The app setting for removing metadata from shared originals.
enum ShareSettings {
  static let removesMetadataKey = "removesMetadataWhenSharing"
  static let removesMetadataDefault = true
}
