import Foundation

nonisolated struct OriginalKey: Hashable, Sendable {
  let project: ProjectID
  let image: ImageID
}

/// Original PNGs for one server, at `<directory>/<project>/<image>/<server's filename>`.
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

  let directory: URL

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

  /// A new, not yet created folder for one download to write into.
  func makeStagingFolder() -> URL {
    directory.appending(components: Self.stagingName, UUID().uuidString, directoryHint: .isDirectory)
  }

  /// Moves a finished download's staging folder into place, replacing any older copy of the same image. Refuses a
  /// file that isn't a PNG, so an empty or non-PNG body is never served from the cache.
  func install(_ file: OriginalFile, stagedIn staging: URL, for key: OriginalKey) throws(GalleryError) -> OriginalFile {
    let staged = staging.appending(component: file.filename, directoryHint: .notDirectory)
    guard Self.isPNG(staged) else { throw .invalidResponse("The Mac didn't send a PNG.") }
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

  /// A copy of the cached `file` without metadata, made by `PNGMetadataFilter` and kept beside it for next time.
  /// The copy is written to staging and renamed into place, so one that exists is complete.
  @concurrent func strippedCopy(of file: OriginalFile, for key: OriginalKey) async throws -> OriginalFile {
    let manager = FileManager.default
    let destination = folder(for: key).appending(
      components: Self.strippedFolderName,
      file.filename,
      directoryHint: .notDirectory
    )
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
    do {
      try manager.createDirectory(at: staging, withIntermediateDirectories: true)
      let staged = staging.appending(component: file.filename, directoryHint: .notDirectory)
      try stripped.write(to: staged)
      try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
      try manager.moveItem(at: staged, to: destination)
    } catch {
      guard manager.fileExists(atPath: destination.path(percentEncoded: false)) else {
        throw GalleryError.storageFailure(error.localizedDescription)
      }
    }
    return copy
  }

  /// Deletes the least recently used originals until the cache is at most `limit` bytes, and any abandoned downloads.
  @concurrent func trim(toBytes limit: Int = OriginalCache.defaultLimit, now: Date = .now) async {
    let manager = FileManager.default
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
      try? manager.removeItem(at: entry.folder)
      total -= entry.size
      let project = entry.folder.deletingLastPathComponent()
      if subfolders(of: project).isEmpty { try? manager.removeItem(at: project) }
    }
  }

  // MARK: - Private

  private static func isPNG(_ url: URL) -> Bool {
    guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
    defer { try? handle.close() }
    return (try? handle.read(upToCount: pngSignature.count)) == pngSignature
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
