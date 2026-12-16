import UIKit

/// Upgrades the viewer to the original PNG from `OriginalStore`, sharing a download already started by Share.
///
/// The viewer shows the download in its status capsule, so progress is reported only once the file is here and
/// being decoded.
nonisolated struct StoreOriginalUpgrader: OriginalUpgrader {
  let store: OriginalStore

  func originalImage(
    for image: GalleryImage,
    in project: ProjectID,
    maxPixel: Int,
    progress: @escaping @MainActor @Sendable (Double) -> Void
  ) async throws -> UIImage? {
    let file = try await store.file(for: image.id, in: project)
    await progress(1)
    do {
      return try await ImageDecoder.downsample(fileAt: file.url, maxPixel: maxPixel)
    } catch is ImageDecoder.DecodeError {
      throw GalleryError.invalidResponse("The original couldn't be decoded.")
    }
  }
}
