import Foundation

/// A temporary folder holding clones of a batch share's files under the names the Mac gave them.
///
/// The share sheet reads the clones, not the cache, so trimming the cache or forgetting the Mac while the sheet is up
/// can't take a file away. On APFS a clone shares the original's blocks, so it costs no space.
nonisolated struct ShareBatchFolder: Sendable {
  static var defaultRoot: URL { URL.temporaryDirectory.appending(component: "Share", directoryHint: .isDirectory) }

  let url: URL

  init(root: URL = ShareBatchFolder.defaultRoot) {
    url = root.appending(component: UUID().uuidString, directoryHint: .isDirectory)
  }

  /// Clones `files` into the folder in order. A name already taken gets " 2", " 3" and so on before its extension.
  func add(_ files: [OriginalFile]) throws(GalleryError) -> [URL] {
    let manager = FileManager.default
    do {
      try manager.createDirectory(at: url, withIntermediateDirectories: true)
      var taken: Set<String> = []
      return try files.map { file in
        let name = Self.uniqueName(file.filename, taken: taken)
        taken.insert(name.lowercased())
        let destination = url.appending(component: name, directoryHint: .notDirectory)
        try manager.copyItem(at: file.url, to: destination)
        return destination
      }
    } catch {
      throw .storageFailure(error.localizedDescription)
    }
  }

  func remove() {
    try? FileManager.default.removeItem(at: url)
  }

  /// `name`, or `name` with the first free number before its extension. `taken` holds lowercased names, since the
  /// file system ignores case.
  static func uniqueName(_ name: String, taken: Set<String>) -> String {
    let safe = name.isEmpty || name.contains("/") ? "Shared file" : name
    guard taken.contains(safe.lowercased()) else { return safe }
    let file = safe as NSString
    let ext = file.pathExtension
    let stem = file.deletingPathExtension
    var number = 2
    while true {
      let candidate = ext.isEmpty ? "\(stem) \(number)" : "\(stem) \(number).\(ext)"
      if !taken.contains(candidate.lowercased()) { return candidate }
      number += 1
    }
  }

  /// Removes batch folders left behind by an earlier launch. Folders made after `launch` belong to this one.
  @concurrent static func sweep(root: URL = ShareBatchFolder.defaultRoot, madeBefore launch: Date) async {
    let manager = FileManager.default
    let keys: Set<URLResourceKey> = [.creationDateKey]
    guard let children = try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys)) else { return }
    for child in children {
      if let created = try? child.resourceValues(forKeys: keys).creationDate, created >= launch { continue }
      try? manager.removeItem(at: child)
    }
  }
}
