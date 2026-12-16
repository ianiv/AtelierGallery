import Foundation

nonisolated enum PairingError: Error, Hashable, Sendable {
  case notPairingLink
  case unsupportedVersion
  case invalidServerURL
  case insecureURL
  case missingToken
  case invalidToken

  var title: String {
    switch self {
    case .notPairingLink: "Not an Atelier Pairing Code"
    case .unsupportedVersion: "Pairing Code Too New"
    case .invalidServerURL: "Invalid Server Address"
    case .insecureURL: "HTTPS Required"
    case .missingToken: "Token Missing"
    case .invalidToken: "Invalid Token"
    }
  }

  var message: String {
    switch self {
    case .notPairingLink:
      "This code doesn't come from Atelier. In Atelier on your Mac, open Settings > Agents > Gallery app to show the pairing code."
    case .unsupportedVersion:
      "This pairing code was made by a newer Atelier. Update Atelier Gallery and try again."
    case .invalidServerURL:
      "Enter your Mac's Tailscale name, like my-mac.tailnet-name.ts.net."
    case .insecureURL:
      "Atelier Gallery connects only over HTTPS. Use the https:// address shown in Atelier."
    case .missingToken:
      "Paste the gallery token shown in Atelier's Gallery app settings."
    case .invalidToken:
      "The token should contain only letters, digits, - and _. Copy it again from Atelier."
    }
  }
}

/// What it takes to pair with a Mac: from a scanned or opened `ateliergallery://connect` link, or typed in by hand.
/// Its descriptions and mirror never include the token.
nonisolated struct PairingLink: Hashable, Identifiable, Sendable {
  static let scheme = "ateliergallery"
  static let defaultBasePath = "/gallery/v1"

  /// Plain HTTP is accepted only for this Mac's loopback, and only in Debug builds, so the simulator can reach a local Atelier.
  #if DEBUG
  static let allowsLoopbackHTTP = true
  #else
  static let allowsLoopbackHTTP = false
  #endif

  let name: String
  let baseURL: URL
  let token: String

  var id: URL { baseURL }

  var endpoint: GalleryEndpoint { GalleryEndpoint(baseURL: baseURL, token: token) }

  init(name: String, baseURL: URL, token: String) {
    self.name = name
    self.baseURL = baseURL
    self.token = token
  }

  init(url: URL, allowsLoopbackHTTP: Bool = PairingLink.allowsLoopbackHTTP) throws(PairingError) {
    guard url.scheme?.lowercased() == Self.scheme, url.host()?.lowercased() == "connect",
      let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
    else { throw .notPairingLink }
    let items = components.queryItems ?? []
    func value(_ name: String) -> String? { items.first { $0.name == name }?.value }

    guard value("v") == "1" else { throw .unsupportedVersion }
    guard let rawURL = value("url"), let serverURL = URL(string: rawURL) else { throw .invalidServerURL }
    let baseURL = try Self.validatedBaseURL(serverURL, allowsLoopbackHTTP: allowsLoopbackHTTP)
    let token = try Self.validatedToken(value("token"))
    let name = value("name")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    self.init(name: name.isEmpty ? (baseURL.host() ?? "Atelier") : name, baseURL: baseURL, token: token)
  }

  /// `host` may be a bare host name ("my-mac.tailnet.ts.net"), host and port, or a full URL; a missing path becomes `/gallery/v1`.
  init(manualHost host: String, token: String, allowsLoopbackHTTP: Bool = PairingLink.allowsLoopbackHTTP) throws(PairingError) {
    let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { throw .invalidServerURL }
    let candidate: URL?
    if trimmed.contains("://") {
      candidate = URL(string: trimmed)
    } else {
      let probe = URLComponents(string: "https://\(trimmed)")
      let isLoopback = probe?.host.map(Self.isLoopbackHost) ?? false
      let scheme = allowsLoopbackHTTP && isLoopback ? "http" : "https"
      candidate = URL(string: "\(scheme)://\(trimmed)")
    }
    guard let candidate else { throw .invalidServerURL }
    let baseURL = try Self.validatedBaseURL(candidate, allowsLoopbackHTTP: allowsLoopbackHTTP)
    let token = try Self.validatedToken(token)
    self.init(name: baseURL.host() ?? "Atelier", baseURL: baseURL, token: token)
  }

  static func isLoopbackHost(_ host: String) -> Bool {
    ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host.lowercased())
  }

  private static func validatedBaseURL(_ url: URL, allowsLoopbackHTTP: Bool) throws(PairingError) -> URL {
    guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
      let host = components.host, !host.isEmpty, components.user == nil, components.password == nil
    else { throw .invalidServerURL }
    switch components.scheme?.lowercased() {
    case "https":
      break
    case "http" where allowsLoopbackHTTP && isLoopbackHost(host):
      break
    case "http":
      throw .insecureURL
    default:
      throw .invalidServerURL
    }
    components.scheme = components.scheme?.lowercased()
    components.host = host.lowercased()
    components.query = nil
    components.fragment = nil
    var path = components.path
    while path.hasSuffix("/") { path.removeLast() }
    components.path = path.isEmpty ? defaultBasePath : path
    guard let normalized = components.url else { throw .invalidServerURL }
    return normalized
  }

  private static func validatedToken(_ token: String?) throws(PairingError) -> String {
    let trimmed = (token ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { throw .missingToken }
    let unpadded = trimmed.prefix { $0 != "=" }
    let padding = trimmed.dropFirst(unpadded.count)
    let alphabet = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
    guard !unpadded.isEmpty, unpadded.allSatisfy(alphabet.contains), padding.allSatisfy({ $0 == "=" }), padding.count <= 2
    else { throw .invalidToken }
    return trimmed
  }
}

nonisolated extension PairingLink: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  var description: String { "PairingLink(\(name), \(baseURL.absoluteString), token: <redacted>)" }
  var debugDescription: String { description }
  var customMirror: Mirror { Mirror(self, children: ["name": name, "baseURL": baseURL]) }
}
