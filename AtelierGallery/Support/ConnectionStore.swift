import Foundation
import Observation

nonisolated enum ConnectionStoreError: Error, Hashable, Sendable {
  case notPaired
  case missingToken
  case keychain(OSStatus)
}

/// The single paired Mac: its record in UserDefaults and its token in the secret store.
@Observable
final class ConnectionStore {
  static let serverKey = "server.v1"

  private(set) var server: ServerRecord?

  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private let secrets: any SecretStore
  @ObservationIgnored private let cacheRoot: URL

  init(defaults: UserDefaults = .standard, secrets: any SecretStore = KeychainStore(), cacheRoot: URL = CacheLocations.defaultRoot) {
    self.defaults = defaults
    self.secrets = secrets
    self.cacheRoot = cacheRoot
    server = defaults.data(forKey: Self.serverKey).flatMap { try? JSONDecoder().decode(ServerRecord.self, from: $0) }
  }

  /// Saves `link` as the paired Mac, replacing any other. Re-pairing the same address keeps the server id,
  /// and so its caches; a different address gets a new id and the old server's token and caches are removed.
  @discardableResult
  func pair(_ link: PairingLink, now: Date = .now) throws(ConnectionStoreError) -> ServerRecord {
    let record: ServerRecord
    if var existing = server, existing.baseURL == link.baseURL {
      existing.name = link.name
      record = existing
    } else {
      record = ServerRecord(id: UUID(), name: link.name, baseURL: link.baseURL, addedAt: now, lastAppVersion: nil)
    }
    do {
      try secrets.write(link.token, account: record.id.uuidString)
    } catch {
      throw .keychain((error as? KeychainError)?.status ?? errSecInternalError)
    }
    if let previous = server, previous.id != record.id {
      removeData(for: previous.id)
    }
    save(record)
    return record
  }

  func updateAppVersion(_ version: String) {
    guard var record = server, record.lastAppVersion != version else { return }
    record.lastAppVersion = version
    save(record)
  }

  /// Forgets the Mac, its token and everything cached from it.
  func disconnect() {
    guard let previous = server else { return }
    removeData(for: previous.id)
    defaults.removeObject(forKey: Self.serverKey)
    server = nil
  }

  func endpoint() throws(ConnectionStoreError) -> GalleryEndpoint {
    guard let server else { throw .notPaired }
    let token: String?
    do {
      token = try secrets.read(account: server.id.uuidString)
    } catch {
      throw .keychain((error as? KeychainError)?.status ?? errSecInternalError)
    }
    guard let token, !token.isEmpty else { throw .missingToken }
    return GalleryEndpoint(baseURL: server.baseURL, token: token)
  }

  private func save(_ record: ServerRecord) {
    if let data = try? JSONEncoder().encode(record) {
      defaults.set(data, forKey: Self.serverKey)
    }
    server = record
  }

  private func removeData(for serverID: UUID) {
    try? secrets.delete(account: serverID.uuidString)
    for directory in CacheLocations.all(for: serverID, root: cacheRoot) {
      try? FileManager.default.removeItem(at: directory)
    }
  }
}
