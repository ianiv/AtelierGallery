import Foundation

/// Where a share's files come from: the original, or a video's file, from disk or the Mac, with its metadata removed
/// when asked. Shared by the single share and the batch share, so both fetch and strip the same way.
nonisolated struct ShareFileSource: Sendable {
  typealias Strip = @Sendable (OriginalFile, OriginalKey) async throws -> OriginalFile

  let store: OriginalStore
  let videos: VideoStore?
  private let strip: Strip
  private let stripVideo: Strip

  init(store: OriginalStore, videos: VideoStore? = nil, strip: Strip? = nil, stripVideo: Strip? = nil) {
    self.store = store
    self.videos = videos
    let cache = store.cache
    self.strip = strip ?? { file, key in try await cache.strippedCopy(of: file, for: key) }
    let videoCache = videos?.cache
    self.stripVideo =
      stripVideo ?? { file, key in
        guard let videoCache else { throw GalleryError.storageFailure("Videos aren't available.") }
        return try await videoCache.strippedCopy(of: file, for: key)
      }
  }

  var servesVideos: Bool { videos != nil }

  /// The request's file if it is already on disk, without asking the Mac.
  func cached(_ request: ShareModel.Request) async -> OriginalFile? {
    let key = request.key
    if request.sharesVideo, let videos { return await videos.cachedFile(for: key.image, in: key.project) }
    return await store.cachedFile(for: key.image, in: key.project)
  }

  /// The request's file, from disk or the Mac. Joins a download already under way for it.
  func fetch(_ request: ShareModel.Request) async throws -> OriginalFile {
    let key = request.key
    if request.sharesVideo, let videos { return try await videos.file(for: key.image, in: key.project) }
    return try await store.file(for: key.image, in: key.project)
  }

  /// The file to share: a copy without metadata if the request asks for one, otherwise `file` itself.
  func prepare(_ file: OriginalFile, for request: ShareModel.Request) async throws -> OriginalFile {
    guard request.removesMetadata else { return file }
    return try await (request.sharesVideo ? stripVideo : strip)(file, request.key)
  }

  /// Keeps the request's file from being trimmed until the lease ends.
  func lease(_ request: ShareModel.Request) -> FileLease {
    if request.sharesVideo, let videos { return videos.leases.hold(request.key) }
    return store.leases.hold(request.key)
  }
}
