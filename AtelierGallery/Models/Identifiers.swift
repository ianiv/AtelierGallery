import Foundation

/// A project's gallery id: base64url (no padding) of its NFC UTF-8 name, so it changes when the project is renamed.
nonisolated struct ProjectID: RawRepresentable, Hashable, Codable, Sendable, CustomStringConvertible {
  let rawValue: String

  init(rawValue: String) {
    self.rawValue = rawValue
  }

  init(_ rawValue: String) {
    self.rawValue = rawValue
  }

  var description: String { rawValue }

  /// The project's name, decoded from the id.
  var name: String? {
    var base64 = rawValue.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
    return Data(base64Encoded: base64).flatMap { String(data: $0, encoding: .utf8) }
  }
}

/// An image's gallery id: Atelier's tensor id as a decimal string. Unique only within its project.
nonisolated struct ImageID: RawRepresentable, Hashable, Codable, Sendable, CustomStringConvertible {
  let rawValue: String

  init(rawValue: String) {
    self.rawValue = rawValue
  }

  init(_ rawValue: String) {
    self.rawValue = rawValue
  }

  var description: String { rawValue }
}

nonisolated enum ThumbnailSize: String, Codable, Hashable, Sendable, CaseIterable {
  case small
  case large
}
