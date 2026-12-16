import Foundation
import Security
import Synchronization

nonisolated protocol SecretStore: Sendable {
  func read(account: String) throws -> String?
  func write(_ secret: String, account: String) throws
  func delete(account: String) throws
}

nonisolated struct KeychainError: Error, Hashable, Sendable {
  let status: OSStatus
}

/// Generic passwords readable after first unlock, kept on this device only and never synced.
nonisolated struct KeychainStore: SecretStore {
  var service = "ca.blogaholics.AtelierGallery.gallery"

  func read(account: String) throws -> String? {
    var query = baseQuery(account: account)
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    switch status {
    case errSecSuccess:
      guard let data = result as? Data else { return nil }
      return String(data: data, encoding: .utf8)
    case errSecItemNotFound:
      return nil
    default:
      throw KeychainError(status: status)
    }
  }

  func write(_ secret: String, account: String) throws {
    let data = Data(secret.utf8)
    let attributes: [String: Any] = [
      kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]
    let status = SecItemUpdate(baseQuery(account: account) as CFDictionary, attributes as CFDictionary)
    switch status {
    case errSecSuccess:
      return
    case errSecItemNotFound:
      var item = baseQuery(account: account)
      item.merge(attributes) { _, new in new }
      let addStatus = SecItemAdd(item as CFDictionary, nil)
      guard addStatus == errSecSuccess else { throw KeychainError(status: addStatus) }
    default:
      throw KeychainError(status: status)
    }
  }

  func delete(account: String) throws {
    let status = SecItemDelete(baseQuery(account: account) as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
  }

  private func baseQuery(account: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecAttrSynchronizable as String: false,
    ]
  }
}

nonisolated final class InMemorySecretStore: SecretStore {
  private let secrets = Mutex<[String: String]>([:])

  init(_ initial: [String: String] = [:]) {
    secrets.withLock { $0 = initial }
  }

  func read(account: String) throws -> String? {
    secrets.withLock { $0[account] }
  }

  func write(_ secret: String, account: String) throws {
    secrets.withLock { $0[account] = secret }
  }

  func delete(account: String) throws {
    secrets.withLock { $0[account] = nil }
  }
}
