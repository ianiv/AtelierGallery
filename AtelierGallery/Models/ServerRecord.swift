import Foundation

/// The paired Mac. The token is not stored here: it lives in the Keychain under `id`.
nonisolated struct ServerRecord: Codable, Hashable, Identifiable, Sendable {
  let id: UUID
  var name: String
  var baseURL: URL
  var addedAt: Date
  var lastAppVersion: String?
}
