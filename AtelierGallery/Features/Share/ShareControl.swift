import SwiftUI

/// Shares the current image's original PNG, or a video's poster frame, through `ShareModel`. A long press offers to
/// share once with the opposite of the "Remove Metadata When Sharing" setting.
struct ShareControl: View {
  let image: GalleryImage
  let project: ProjectID
  let share: ShareModel

  @AppStorage(ShareSettings.removesMetadataKey) private var removesMetadata = ShareSettings.removesMetadataDefault

  var body: some View {
    Button(Self.title(for: image), systemImage: "square.and.arrow.up") {
      share.start(image, in: project, removingMetadata: removesMetadata)
    }
    .disabled(!share.isIdle)
    .background(ShareAnchor(presenter: share.presenter))
    .contextMenu {
      Button(Self.alternateTitle(for: image, removesMetadata: removesMetadata), systemImage: "square.and.arrow.up") {
        share.start(image, in: project, removingMetadata: !removesMetadata)
      }
      .accessibilityIdentifier("viewer.shareAlternate")
    }
    .accessibilityIdentifier("viewer.share")
  }

  static func title(for image: GalleryImage) -> String {
    image.isVideo ? "Share Poster Frame" : "Share"
  }

  /// The context menu's one-off choice: the opposite of the setting.
  static func alternateTitle(for image: GalleryImage, removesMetadata: Bool) -> String {
    let subject = image.isVideo ? "Share Poster Frame" : "Share"
    return removesMetadata ? "\(subject) with Metadata" : "\(subject) without Metadata"
  }
}

/// The app setting for removing metadata from shared originals.
enum ShareSettings {
  static let removesMetadataKey = "removesMetadataWhenSharing"
  static let removesMetadataDefault = true
}
