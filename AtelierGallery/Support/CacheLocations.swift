import Foundation

/// Every on-disk cache is keyed by server id, so pairing with a different Mac never shows another Mac's images.
nonisolated enum CacheLocations {
  static var defaultRoot: URL { URL.cachesDirectory }

  private static let kinds = ["Thumbs", "Originals", "Listings"]

  static func thumbnails(for serverID: UUID, root: URL = defaultRoot) -> URL {
    directory("Thumbs", for: serverID, root: root)
  }

  static func originals(for serverID: UUID, root: URL = defaultRoot) -> URL {
    directory("Originals", for: serverID, root: root)
  }

  static func listings(for serverID: UUID, root: URL = defaultRoot) -> URL {
    directory("Listings", for: serverID, root: root)
  }

  static func all(for serverID: UUID, root: URL = defaultRoot) -> [URL] {
    kinds.map { directory($0, for: serverID, root: root) }
  }

  /// Caches set aside by `discard(for:root:)`, waiting for `purge(keeping:root:)`.
  static func trash(root: URL = defaultRoot) -> URL {
    root.appending(component: "Trash", directoryHint: .isDirectory)
  }

  /// Moves a server's caches into the trash. A rename on one volume is quick at any size, so this is safe
  /// to call from the main actor, unlike deleting thousands of thumbnails.
  static func discard(for serverID: UUID, root: URL = defaultRoot) {
    let manager = FileManager.default
    let trash = trash(root: root)
    try? manager.createDirectory(at: trash, withIntermediateDirectories: true)
    for directory in all(for: serverID, root: root) {
      try? manager.moveItem(at: directory, to: trash.appending(component: UUID().uuidString, directoryHint: .isDirectory))
    }
  }

  /// Empties the trash and deletes the caches of every server but `serverID`. A load that was still running when
  /// its server was forgotten can recreate that server's folder, so discarding alone isn't enough.
  @concurrent static func purge(keeping serverID: UUID?, root: URL = defaultRoot) async {
    let manager = FileManager.default
    try? manager.removeItem(at: trash(root: root))
    for kind in kinds {
      let parent = root.appending(component: kind, directoryHint: .isDirectory)
      guard let children = try? manager.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil) else { continue }
      for child in children where child.lastPathComponent != serverID?.uuidString {
        try? manager.removeItem(at: child)
      }
    }
  }

  private static func directory(_ kind: String, for serverID: UUID, root: URL) -> URL {
    root.appending(components: kind, serverID.uuidString, directoryHint: .isDirectory)
  }
}
