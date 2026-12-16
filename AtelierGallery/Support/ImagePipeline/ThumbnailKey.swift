import Foundation

/// Identifies one thumbnail. Tensor ids are unique only within a project, so the project is part of the key.
nonisolated struct ThumbnailKey: Hashable, Sendable {
  let serverID: UUID
  let project: ProjectID
  let image: ImageID
  let size: ThumbnailSize

  /// Small thumbnails are about 384 px on their short side; a little upscaling beyond that isn't noticeable.
  /// 440 keeps three columns of a Pro Max phone on small thumbnails.
  static let smallLimit = 440

  /// Chooses the server size for a cell that needs `pixels` pixels on its side.
  static func size(forPixels pixels: Int) -> ThumbnailSize {
    pixels <= smallLimit ? .small : .large
  }

  init(serverID: UUID, project: ProjectID, image: ImageID, size: ThumbnailSize) {
    self.serverID = serverID
    self.project = project
    self.image = image
    self.size = size
  }

  init(serverID: UUID, project: ProjectID, image: ImageID, maxPixel: Int) {
    self.init(serverID: serverID, project: project, image: image, size: Self.size(forPixels: maxPixel))
  }

  /// True when both keys name the same image, whatever their sizes.
  func isSameImage(as other: ThumbnailKey) -> Bool {
    serverID == other.serverID && project == other.project && image == other.image
  }

  var storageName: String { "\(project.rawValue)/\(image.rawValue)/\(size.rawValue)" }
}

/// Rounds a requested pixel size up to a few buckets, so nearby cell sizes share decoded images.
nonisolated enum PixelBucket {
  static let buckets = [128, 256, 384, 512, 768, 1024, 1536, 2048, 3072, 4096]

  static func bucket(for maxPixel: Int) -> Int {
    buckets.first { $0 >= maxPixel } ?? buckets[buckets.count - 1]
  }
}
