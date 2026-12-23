import Foundation

nonisolated struct OriginalKey: Hashable, Sendable {
  let project: ProjectID
  let image: ImageID
}

/// Original PNGs for one server, at `<directory>/<project>/<image>/<server's filename>`. `VideoCache` keeps video files
/// the same way, with `contents` set to `.video`.
///
/// Downloads land in a staging folder that is renamed into place whole, so an image's folder that exists is complete.
/// A `.poster` file beside the PNG marks a video's poster frame, and `stripped/<server's filename>` holds a copy
/// without metadata once one has been shared that way. Reads refresh the PNG's date, so trimming is LRU.
nonisolated struct OriginalCache: Sendable {
  static let defaultLimit = 1024 * 1024 * 1024
  static let pngSignature = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

  private static let posterMarker = ".poster"
  private static let strippedFolderName = "stripped"
  private static let stagingName = ".staging"
  /// Staging folders this old were left by a download that never finished, such as one in an app that was killed.
  private static let abandonedStagingAge: TimeInterval = 60 * 60

  /// What an installed file must be.
  enum Contents: Sendable {
    case png
    /// An MP4 or QuickTime movie.
    case video
  }

  let directory: URL
  var contents = Contents.png

  func folder(for key: OriginalKey) -> URL {
    directory.appending(
      components: Self.pathComponent(key.project.rawValue),
      Self.pathComponent(key.image.rawValue),
      directoryHint: .isDirectory
    )
  }

  /// The cached original for `key`, if a download of it has finished.
  func file(for key: OriginalKey) -> OriginalFile? {
    let folder = folder(for: key)
    let manager = FileManager.default
    guard let names = try? manager.contentsOfDirectory(atPath: folder.path(percentEncoded: false)),
      let name = names.first(where: { !$0.hasPrefix(".") && $0 != Self.strippedFolderName })
    else { return nil }
    let url = folder.appending(component: name, directoryHint: .notDirectory)
    try? manager.setAttributes([.modificationDate: Date.now], ofItemAtPath: url.path(percentEncoded: false))
    return OriginalFile(url: url, filename: name, isPoster: names.contains(Self.posterMarker))
  }

  /// Whether a download of `key` has finished, without counting as a use.
  func hasFile(for key: OriginalKey) -> Bool {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: folder(for: key).path(percentEncoded: false))) ?? []
    return names.contains { !$0.hasPrefix(".") && $0 != Self.strippedFolderName }
  }

  /// The images in `project` with a finished download.
  func cachedImages(in project: ProjectID) -> Set<ImageID> {
    let folder = directory.appending(component: Self.pathComponent(project.rawValue), directoryHint: .isDirectory)
    var images: Set<ImageID> = []
    for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? [] {
      guard let id = name.removingPercentEncoding else { continue }
      let image = ImageID(id)
      if hasFile(for: OriginalKey(project: project, image: image)) { images.insert(image) }
    }
    return images
  }

  /// A new, not yet created folder for one download to write into.
  func makeStagingFolder() -> URL {
    directory.appending(components: Self.stagingName, UUID().uuidString, directoryHint: .isDirectory)
  }

  /// Moves a finished download's staging folder into place, replacing any older copy of the same image. Refuses a
  /// file that isn't a PNG (or a movie, for `.video`), so an empty or wrong body is never served from the cache.
  func install(_ file: OriginalFile, stagedIn staging: URL, for key: OriginalKey) throws(GalleryError) -> OriginalFile {
    let staged = staging.appending(component: file.filename, directoryHint: .notDirectory)
    switch contents {
    case .png:
      guard Self.isPNG(staged) else { throw .invalidResponse("The Mac didn't send a PNG.") }
    case .video:
      guard Self.isMovie(staged) else { throw .invalidResponse("The Mac didn't send a video file.") }
    }
    let manager = FileManager.default
    let destination = folder(for: key)
    do {
      if file.isPoster {
        try Data().write(to: staging.appending(component: Self.posterMarker, directoryHint: .notDirectory))
      }
      try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
      if manager.fileExists(atPath: destination.path(percentEncoded: false)) {
        try manager.removeItem(at: destination)
      }
      try manager.moveItem(at: staging, to: destination)
    } catch {
      throw .storageFailure(error.localizedDescription)
    }
    return OriginalFile(
      url: destination.appending(component: file.filename, directoryHint: .notDirectory),
      filename: file.filename,
      isPoster: file.isPoster
    )
  }

  /// Where the copy of `file` without metadata is kept.
  func strippedURL(of file: OriginalFile, for key: OriginalKey) -> URL {
    folder(for: key).appending(components: Self.strippedFolderName, file.filename, directoryHint: .notDirectory)
  }

  /// Renames a finished stripped copy at `staged` into place beside the original. Another strip of the same file may
  /// have got there first, which is as good.
  func installStripped(_ staged: URL, as destination: URL) throws(GalleryError) {
    let manager = FileManager.default
    do {
      try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
      try manager.moveItem(at: staged, to: destination)
    } catch {
      guard manager.fileExists(atPath: destination.path(percentEncoded: false)) else {
        throw .storageFailure(error.localizedDescription)
      }
    }
  }

  /// A copy of the cached `file` without metadata, made by `PNGMetadataFilter` and kept beside it for next time.
  /// The copy is written to staging and renamed into place, so one that exists is complete.
  @concurrent func strippedCopy(of file: OriginalFile, for key: OriginalKey) async throws -> OriginalFile {
    let manager = FileManager.default
    let destination = strippedURL(of: file, for: key)
    let copy = OriginalFile(url: destination, filename: file.filename, isPoster: file.isPoster)
    if manager.fileExists(atPath: destination.path(percentEncoded: false)) { return copy }
    let stripped: Data
    do {
      stripped = try PNGMetadataFilter.strip(try Data(contentsOf: file.url, options: .alwaysMapped))
    } catch PNGMetadataFilter.Failure.unknownCriticalChunk(let type) {
      throw GalleryError.invalidResponse(
        "The original has a \(type) chunk this app doesn't know, so its metadata couldn't be removed safely. "
          + "Touch and hold Share to share it with its metadata."
      )
    } catch is PNGMetadataFilter.Failure {
      throw GalleryError.invalidResponse("The original isn't a valid PNG, so its metadata couldn't be removed.")
    } catch {
      throw GalleryError.storageFailure(error.localizedDescription)
    }
    try Task.checkCancellation()
    let staging = makeStagingFolder()
    defer { try? manager.removeItem(at: staging) }
    let staged = staging.appending(component: file.filename, directoryHint: .notDirectory)
    do {
      try manager.createDirectory(at: staging, withIntermediateDirectories: true)
      try stripped.write(to: staged)
    } catch {
      throw GalleryError.storageFailure(error.localizedDescription)
    }
    try installStripped(staged, as: destination)
    return copy
  }

  /// Deletes the least recently used originals until the cache is at most `limit` bytes, and any abandoned downloads.
  /// The files for `kept` stay even when the cache is still over its limit without them.
  @concurrent func trim(
    toBytes limit: Int = OriginalCache.defaultLimit,
    keeping kept: Set<OriginalKey> = [],
    now: Date = .now
  ) async {
    let manager = FileManager.default
    let keptFolders = Set(kept.map { Self.comparablePath(folder(for: $0)) })
    removeAbandonedStaging(now: now)
    var entries: [(folder: URL, date: Date, size: Int)] = []
    for project in subfolders(of: directory) {
      for image in subfolders(of: project) {
        if Task.isCancelled { return }
        if let entry = Self.measure(image) { entries.append((image, entry.date, entry.size)) }
      }
    }
    var total = entries.reduce(0) { $0 + $1.size }
    guard total > limit else { return }
    for entry in entries.sorted(by: { $0.date < $1.date }) {
      guard total > limit else { break }
      if keptFolders.contains(Self.comparablePath(entry.folder)) { continue }
      try? manager.removeItem(at: entry.folder)
      total -= entry.size
      let project = entry.folder.deletingLastPathComponent()
      if subfolders(of: project).isEmpty { try? manager.removeItem(at: project) }
    }
  }

  // MARK: - Private

  /// A folder's path without the trailing slash a directory URL may or may not have.
  private static func comparablePath(_ folder: URL) -> String {
    var path = folder.standardizedFileURL.path(percentEncoded: false)
    while path.count > 1, path.hasSuffix("/") { path.removeLast() }
    return path
  }

  private static func isPNG(_ url: URL) -> Bool {
    guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
    defer { try? handle.close() }
    return (try? handle.read(upToCount: pngSignature.count)) == pngSignature
  }

  /// MP4 and QuickTime files are a sequence of boxes, each a 32-bit size then a type; a movie starts with one of these.
  private static func isMovie(_ url: URL) -> Bool {
    guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
    defer { try? handle.close() }
    guard let header = try? handle.read(upToCount: 8), header.count == 8 else { return false }
    guard let type = String(bytes: header.suffix(4), encoding: .ascii) else { return false }
    return ["ftyp", "moov", "mdat", "wide", "free", "skip"].contains(type)
  }

  private func removeAbandonedStaging(now: Date) {
    let staging = directory.appending(component: Self.stagingName, directoryHint: .isDirectory)
    for folder in subfolders(of: staging, includingHidden: true) {
      let created = (try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
      if now.timeIntervalSince(created) > Self.abandonedStagingAge {
        try? FileManager.default.removeItem(at: folder)
      }
    }
  }

  private func subfolders(of folder: URL, includingHidden: Bool = false) -> [URL] {
    let urls =
      (try? FileManager.default.contentsOfDirectory(
        at: folder,
        includingPropertiesForKeys: [.isDirectoryKey],
        options: includingHidden ? [] : [.skipsHiddenFiles]
      )) ?? []
    return urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
  }

  /// The newest date and total size of the files in one image's folder, its stripped copy included.
  private static func measure(_ folder: URL) -> (date: Date, size: Int)? {
    let keys: Set<URLResourceKey> = [.contentModificationDateKey, .totalFileAllocatedSizeKey, .isRegularFileKey]
    guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys)) else {
      return nil
    }
    var date = Date.distantPast
    var size = 0
    for case let file as URL in files {
      guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true else { continue }
      date = max(date, values.contentModificationDate ?? .distantPast)
      size += values.totalFileAllocatedSize ?? 0
    }
    return (date, size)
  }

  /// IDs come from the server, so anything that could escape the cache folder is percent-encoded.
  private static func pathComponent(_ id: String) -> String {
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
    let encoded = id.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    return encoded.isEmpty ? "%" : encoded
  }
}
