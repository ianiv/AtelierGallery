import Foundation
import SwiftUI

/// Everything needed to talk to the paired Mac, replaced as a whole when the pairing changes.
nonisolated final class GalleryContext: Sendable {
  let serverID: UUID
  let client: GalleryClient
  let thumbnails: ThumbnailPipeline
  let originals: OriginalStore
  let videos: VideoStore
  let cacheRoot: URL

  init(
    serverID: UUID,
    client: GalleryClient,
    thumbnails: ThumbnailPipeline,
    originals: OriginalStore,
    videos: VideoStore? = nil,
    cacheRoot: URL = CacheLocations.defaultRoot
  ) {
    self.serverID = serverID
    self.client = client
    self.thumbnails = thumbnails
    self.originals = originals
    self.videos = videos ?? VideoStore(client: client, directory: CacheLocations.videos(for: serverID, root: cacheRoot))
    self.cacheRoot = cacheRoot
  }

  convenience init(
    serverID: UUID,
    endpoint: GalleryEndpoint,
    session: URLSession = GallerySession.shared,
    cacheRoot: URL = CacheLocations.defaultRoot
  ) {
    let client = GalleryClient(endpoint: endpoint, session: session)
    let disk = DiskCache(directory: CacheLocations.thumbnails(for: serverID, root: cacheRoot))
    self.init(
      serverID: serverID,
      client: client,
      thumbnails: ThumbnailPipeline(client: client, disk: disk),
      originals: OriginalStore(client: client, directory: CacheLocations.originals(for: serverID, root: cacheRoot)),
      cacheRoot: cacheRoot
    )
  }

  func thumbnailKey(_ image: ImageID, in project: ProjectID, maxPixel: Int) -> ThumbnailKey {
    ThumbnailKey(serverID: serverID, project: project, image: image, maxPixel: maxPixel)
  }

  func thumbnailKey(_ image: ImageID, in project: ProjectID, size: ThumbnailSize) -> ThumbnailKey {
    ThumbnailKey(serverID: serverID, project: project, image: image, size: size)
  }

  var originalsDirectory: URL { CacheLocations.originals(for: serverID, root: cacheRoot) }
  var listingsDirectory: URL { CacheLocations.listings(for: serverID, root: cacheRoot) }
}

extension EnvironmentValues {
  @Entry var galleryContext: GalleryContext?
}
