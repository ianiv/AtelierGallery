import Foundation

nonisolated struct ServerInfo: Codable, Hashable, Sendable {
  static let expectedAPI = "atelier-gallery"
  static let supportedVersion = 1

  let api: String
  let version: Int
  let serverName: String
  let appVersion: String
  let thumbnailSizes: [String]

  enum CodingKeys: String, CodingKey {
    case api
    case version
    case serverName = "server_name"
    case appVersion = "app_version"
    case thumbnailSizes = "thumbnail_sizes"
  }
}
