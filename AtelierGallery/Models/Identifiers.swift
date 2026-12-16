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
