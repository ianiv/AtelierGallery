import Foundation

/// Video files for one server, at `<directory>/<project>/<image>/<server's filename>`, kept apart from the originals
/// with their own budget. A copy without metadata goes in `stripped/` beside the file once one has been shared that
/// way. Reads refresh the file's date, so trimming is LRU among the videos not in use.
///
/// A video's ETag is immutable, so a file that is here is current and never needs asking about again.
nonisolated struct VideoCache: Sendable {
  static let defaultLimit = 2 * 1024 * 1024 * 1024

  let storage: OriginalCache

  init(directory: URL) {
    storage = OriginalCache(directory: directory, contents: .video)
  }

  var directory: URL { storage.directory }

  func file(for key: OriginalKey) -> OriginalFile? {
    storage.file(for: key)
  }

  func hasFile(for key: OriginalKey) -> Bool {
    storage.hasFile(for: key)
  }

  /// The images in `project` whose video is here.
  @concurrent func cachedImages(in project: ProjectID) async -> Set<ImageID> {
    storage.cachedImages(in: project)
  }

  func makeStagingFolder() -> URL {
    storage.makeStagingFolder()
  }

  func install(_ file: OriginalFile, stagedIn staging: URL, for key: OriginalKey) throws(GalleryError) -> OriginalFile {
    try storage.install(file, stagedIn: staging, for: key)
  }

  /// A copy of the cached `file` without metadata, made by `VideoMetadataFilter` and kept beside it for next time.
  @concurrent func strippedCopy(of file: OriginalFile, for key: OriginalKey) async throws -> OriginalFile {
    let manager = FileManager.default
    let destination = storage.strippedURL(of: file, for: key)
    let copy = OriginalFile(url: destination, filename: file.filename, isPoster: false)
    if manager.fileExists(atPath: destination.path(percentEncoded: false)) { return copy }
    let staging = storage.makeStagingFolder()
    defer { try? manager.removeItem(at: staging) }
    let staged = staging.appending(component: file.filename, directoryHint: .notDirectory)
    do {
      try manager.createDirectory(at: staging, withIntermediateDirectories: true)
    } catch {
      throw GalleryError.storageFailure(error.localizedDescription)
    }
    try await VideoMetadataFilter.strip(file.url, to: staged)
    try Task.checkCancellation()
    try storage.installStripped(staged, as: destination)
    return copy
  }

  /// Removes the least recently used videos until the cache fits `limit`, but never one in `keeping`.
  @concurrent func trim(
    toBytes limit: Int = VideoCache.defaultLimit,
    keeping kept: Set<OriginalKey> = [],
    now: Date = .now
  ) async {
    await storage.trim(toBytes: limit, keeping: kept, now: now)
  }
}
