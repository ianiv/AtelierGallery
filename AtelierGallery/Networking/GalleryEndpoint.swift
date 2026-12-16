import Foundation

/// Where and how to reach one Atelier gallery. Its descriptions and mirror never include the token.
nonisolated struct GalleryEndpoint: Hashable, Sendable {
  let baseURL: URL
  let token: String
}

nonisolated extension GalleryEndpoint: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  var description: String { "GalleryEndpoint(\(baseURL.absoluteString), token: <redacted>)" }
  var debugDescription: String { description }
  var customMirror: Mirror { Mirror(self, children: ["baseURL": baseURL]) }
}

nonisolated struct OriginalFile: Hashable, Sendable {
  let url: URL
  let filename: String
  /// True when the image is a video and the server sent a PNG of its first frame.
  let isPoster: Bool
}
