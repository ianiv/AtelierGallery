import Observation
import UIKit

/// Upgrades the viewer to the original PNG from `OriginalStore`, sharing a download already started by Share.
nonisolated struct StoreOriginalUpgrader: OriginalUpgrader {
  let store: OriginalStore

  func originalImage(
    for image: GalleryImage,
    in project: ProjectID,
    maxPixel: Int,
    progress: @escaping @MainActor @Sendable (Double) -> Void
  ) async throws -> UIImage? {
    let download = await store.downloads.download(for: image.id, in: project)
    let watcher = Task { @MainActor in
      for await fraction in Observations({ download.fraction }) where download.isActive {
        progress(fraction)
      }
    }
    defer { watcher.cancel() }
    let file = try await store.file(for: image.id, in: project)
    do {
      return try await ImageDecoder.downsample(fileAt: file.url, maxPixel: maxPixel)
    } catch is ImageDecoder.DecodeError {
      throw GalleryError.invalidResponse("The original couldn't be decoded.")
    }
  }
}
