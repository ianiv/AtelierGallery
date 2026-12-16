import LinkPresentation
import UIKit
import UniformTypeIdentifiers

/// The share sheet's item: the PNG's file URL, so the sheet offers Save Image and uses the file's name, with link
/// metadata that titles the sheet and shows the small thumbnail instead of decoding the original. The metadata has no
/// URL: the sheet would show a file URL's name again below the title.
///
/// The share sheet calls these methods on background queues, so the item is nonisolated and immutable.
nonisolated final class OriginalShareItem: NSObject, UIActivityItemSource, Sendable {
  private let url: URL
  private let title: String
  private let icon: UIImage?

  init(url: URL, title: String, icon: UIImage?) {
    self.url = url
    self.title = title
    self.icon = icon
  }

  func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
    url
  }

  func activityViewController(
    _ activityViewController: UIActivityViewController,
    itemForActivityType activityType: UIActivity.ActivityType?
  ) -> Any? {
    url
  }

  func activityViewController(
    _ activityViewController: UIActivityViewController,
    dataTypeIdentifierForActivityType activityType: UIActivity.ActivityType?
  ) -> String {
    UTType.png.identifier
  }

  func activityViewControllerLinkMetadata(_ activityViewController: UIActivityViewController) -> LPLinkMetadata? {
    let metadata = LPLinkMetadata()
    metadata.title = title
    if let icon {
      metadata.iconProvider = NSItemProvider(object: icon)
    }
    return metadata
  }
}
