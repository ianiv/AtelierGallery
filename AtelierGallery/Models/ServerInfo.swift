import Foundation

nonisolated struct ServerInfo: Codable, Hashable, Sendable {
  static let expectedAPI = "atelier-gallery"
  static let supportedVersion = 1
  static let ratingCapability = "rating"
  static let videoCapability = "video"

  let api: String
  let version: Int
  let serverName: String
  let appVersion: String
  let thumbnailSizes: [String]
  /// Optional features; older servers leave the key out.
  let capabilities: [String]

  init(
    api: String,
    version: Int,
    serverName: String,
    appVersion: String,
    thumbnailSizes: [String],
    capabilities: [String] = []
  ) {
    self.api = api
    self.version = version
    self.serverName = serverName
    self.appVersion = appVersion
    self.thumbnailSizes = thumbnailSizes
    self.capabilities = capabilities
  }

  init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    api = try container.decode(String.self, forKey: .api)
    version = try container.decode(Int.self, forKey: .version)
    serverName = try container.decode(String.self, forKey: .serverName)
    appVersion = try container.decode(String.self, forKey: .appVersion)
    thumbnailSizes = try container.decode([String].self, forKey: .thumbnailSizes)
    capabilities = try container.decodeIfPresent([String].self, forKey: .capabilities) ?? []
  }

  /// Whether the gallery token may set star ratings.
  var supportsRating: Bool { capabilities.contains(Self.ratingCapability) }

  /// Whether the Mac serves video files, so the viewer can play them.
  var supportsVideo: Bool { capabilities.contains(Self.videoCapability) }

  enum CodingKeys: String, CodingKey {
    case api
    case version
    case serverName = "server_name"
    case appVersion = "app_version"
    case thumbnailSizes = "thumbnail_sizes"
    case capabilities
  }
}
