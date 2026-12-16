import Foundation

/// Every on-disk cache is keyed by server id, so pairing with a different Mac never shows another Mac's images.
nonisolated enum CacheLocations {
  static var defaultRoot: URL { URL.cachesDirectory }

  static func thumbnails(for serverID: UUID, root: URL = defaultRoot) -> URL {
    root.appending(components: "Thumbs", serverID.uuidString, directoryHint: .isDirectory)
  }

  static func originals(for serverID: UUID, root: URL = defaultRoot) -> URL {
    root.appending(components: "Originals", serverID.uuidString, directoryHint: .isDirectory)
  }

  static func listings(for serverID: UUID, root: URL = defaultRoot) -> URL {
    root.appending(components: "Listings", serverID.uuidString, directoryHint: .isDirectory)
  }

  static func all(for serverID: UUID, root: URL = defaultRoot) -> [URL] {
    [thumbnails(for: serverID, root: root), originals(for: serverID, root: root), listings(for: serverID, root: root)]
  }
}
