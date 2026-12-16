import Foundation
import Observation

/// Why a pairing attempt failed, in terms the Connect screens can show.
enum ConnectFailure: Equatable {
  case pairing(PairingError)
  case gallery(GalleryError)
  case storage(ConnectionStoreError)

  var title: String {
    switch self {
    case .pairing(let error): error.title
    case .gallery(let error): error.title
    case .storage: "Couldn't Save the Token"
    }
  }

  var message: String {
    switch self {
    case .pairing(let error): error.message
    case .gallery(let error): error.explanation
    case .storage: "This device's keychain refused to store the gallery token."
    }
  }

  var recovery: String? {
    switch self {
    case .pairing: nil
    case .gallery(let error): error.recovery
    case .storage: "Unlock this device and try again."
    }
  }

  var symbolName: String {
    switch self {
    case .pairing: "qrcode"
    case .gallery(let error): error.symbolName
    case .storage: "key"
    }
  }
}

/// One verification attempt; a new value restarts the attempt, and leaving the screen cancels it.
nonisolated struct ConnectRequest: Hashable, Sendable {
  let id = UUID()
  let link: PairingLink
}

nonisolated extension ConnectRequest: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  var description: String { "ConnectRequest(\(id.uuidString), link: \(link))" }
  var debugDescription: String { description }
  var customMirror: Mirror { Mirror(self, children: ["id": id, "link": link]) }
}

/// Verifies a pairing against its Mac with /info before anything is saved.
@Observable
final class ConnectModel {
  enum State: Equatable {
    case idle
    case verifying(host: String)
    case failed(ConnectFailure)
  }

  var host = ""
  var token = ""
  var request: ConnectRequest?
  private(set) var state = State.idle

  @ObservationIgnored private let session: URLSession

  init(session: URLSession = GallerySession.shared) {
    self.session = session
  }

  var isVerifying: Bool {
    if case .verifying = state { true } else { false }
  }

  var canSubmit: Bool {
    !isVerifying && !host.trimmingCharacters(in: .whitespaces).isEmpty && !token.trimmingCharacters(in: .whitespaces).isEmpty
  }

  var failure: ConnectFailure? {
    if case .failed(let failure) = state { failure } else { nil }
  }

  func submitManualEntry() {
    do {
      request = ConnectRequest(link: try PairingLink(manualHost: host, token: token))
    } catch {
      state = .failed(.pairing(error))
    }
  }

  func submitScanned(_ url: URL) {
    do {
      let link = try PairingLink(url: url)
      host = link.baseURL.absoluteString
      token = link.token
      request = ConnectRequest(link: link)
    } catch {
      state = .failed(.pairing(error))
    }
  }

  func run(_ request: ConnectRequest, adopt: (PairingLink, ServerInfo) throws(ConnectionStoreError) -> Void) async {
    state = .verifying(host: request.link.baseURL.host() ?? request.link.name)
    do {
      let info = try await GalleryClient(endpoint: request.link.endpoint, session: session).info()
      try adopt(request.link, info)
      state = .idle
    } catch let error as GalleryError {
      state = .failed(.gallery(error))
    } catch let error as ConnectionStoreError {
      state = .failed(.storage(error))
    } catch {
      state = .idle
    }
    if self.request == request { self.request = nil }
  }
}
