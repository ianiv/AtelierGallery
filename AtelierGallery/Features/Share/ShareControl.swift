import SwiftUI

/// Shares the current image's original PNG, or a video's poster frame. The PNG downloads when the share sheet asks
/// for it; `OriginalDownloadStatus` shows how that is going.
struct ShareControl: View {
  let image: GalleryImage
  let project: ProjectID
  let context: GalleryContext

  @State private var preview: Image?

  private var download: OriginalDownload {
    context.originals.downloads.download(for: image.id, in: project)
  }

  var body: some View {
    let item = OriginalPNG(image: image, project: project, cached: download.file, store: context.originals)
    let title = image.isVideo ? "Poster Frame · \(item.filename)" : item.filename
    ShareLink(item: item, preview: SharePreview(title, image: preview ?? Image(systemName: "photo"))) {
      Label(Self.title(for: image), systemImage: "square.and.arrow.up")
    }
    .accessibilityIdentifier("viewer.share")
    .task(id: image.id) {
      preview = nil
      _ = await context.originals.cachedFile(for: image.id, in: project)
      let key = context.thumbnailKey(image.id, in: project, size: .small)
      if let thumbnail = try? await context.thumbnails.image(for: key, maxPixel: 512) {
        preview = Image(uiImage: thumbnail)
      }
    }
  }

  static func title(for image: GalleryImage) -> String {
    image.isVideo ? "Share Poster Frame" : "Share"
  }
}
