import Foundation

/// Every failure the gallery client reports. Client methods throw only this or `CancellationError`.
nonisolated enum GalleryError: Error, Hashable, Sendable {
  case notOnTailnet
  case unreachable(URLError.Code)
  case tlsFailure
  case unauthorized
  case forbidden
  case galleryDisabled
  case notFound(code: String)
  case busy(retryAfter: Duration?)
  case badRequest(String)
  case server(status: Int, message: String)
  case incompatibleAPI(api: String, version: Int)
  case invalidResponse(String)
  case storageFailure(String)
  /// The Mac was still preparing a video when the app stopped waiting.
  case preparationTimedOut
  /// The connection dropped after a file had started to arrive.
  case downloadInterrupted

  /// Failures that mean the Mac can't be reached right now, as opposed to the Mac refusing the request.
  var isConnectivityProblem: Bool {
    switch self {
    case .notOnTailnet, .unreachable, .tlsFailure, .downloadInterrupted: true
    default: false
    }
  }

  var isProjectGone: Bool { self == .notFound(code: "project_not_found") }

  /// The server answered, but with some other API than Atelier's gallery.
  var isOtherAPI: Bool {
    if case .incompatibleAPI(let api, _) = self { api != ServerInfo.expectedAPI } else { false }
  }

  var title: String {
    switch self {
    case .notOnTailnet: "Mac Not Found"
    case .unreachable(let code) where code == .notConnectedToInternet: "You're Offline"
    case .unreachable: "Mac Not Responding"
    case .tlsFailure: "Secure Connection Failed"
    case .unauthorized: "Token Not Accepted"
    case .forbidden: "Access Denied"
    case .galleryDisabled: "Gallery App Is Off"
    case .notFound: "Not Found"
    case .busy: "Mac Is Busy"
    case .badRequest: "Request Not Understood"
    case .server: "Atelier Had a Problem"
    case .incompatibleAPI: isOtherAPI ? "Not an Atelier Gallery" : "Update Needed"
    case .invalidResponse: "Unexpected Response"
    case .storageFailure: "Couldn't Save File"
    case .preparationTimedOut: "Video Took Too Long"
    case .downloadInterrupted: "Download Interrupted"
    }
  }

  var explanation: String {
    switch self {
    case .notOnTailnet:
      "This device couldn't find your Mac's address. It's probably not connected to your tailnet."
    case .unreachable(let code) where code == .notConnectedToInternet:
      "This device has no network connection."
    case .unreachable:
      "Your Mac didn't answer. It may be asleep, Atelier may not be running, or Tailscale may be off on one of the devices."
    case .tlsFailure:
      "The Mac's HTTPS certificate couldn't be verified. HTTPS certificates may be turned off for your tailnet."
    case .unauthorized:
      "Atelier didn't accept the gallery token. It may have been reset on the Mac."
    case .forbidden:
      "Atelier refused this device. Only devices on your own tailnet, signed in to the Mac's Tailscale account, are allowed."
    case .galleryDisabled:
      "Atelier is running, but its Gallery app setting is turned off."
    case .notFound(let code) where code == "project_not_found":
      "This project is no longer in Atelier. It may have been renamed or deleted."
    case .notFound(let code) where code == "not_a_video":
      "Atelier says this item is a still image, not a video."
    case .notFound:
      "Atelier couldn't find this item. It may have been deleted."
    case .busy:
      "Atelier is busy rendering other images."
    case .badRequest(let message):
      message.isEmpty ? "Atelier didn't understand a request from this app." : message
    case .server(let status, let message):
      message.isEmpty ? "Atelier returned an error (HTTP \(status))." : message
    case .incompatibleAPI where isOtherAPI:
      "This server isn't an Atelier gallery."
    case .incompatibleAPI(let api, let version):
      "This Mac offers \(api) version \(version), which this version of Atelier Gallery doesn't support."
    case .invalidResponse(let detail):
      "Atelier sent a response this app couldn't read. \(detail)"
    case .storageFailure(let detail):
      "The file couldn't be saved on this device. \(detail)"
    case .preparationTimedOut:
      "Atelier was still preparing the video when this app stopped waiting."
    case .downloadInterrupted:
      "The connection to your Mac was lost while the file was downloading."
    }
  }

  var recovery: String {
    switch self {
    case .notOnTailnet:
      "Turn on Tailscale on this device and check that it's signed in to the same tailnet as your Mac."
    case .unreachable(let code) where code == .notConnectedToInternet:
      "Connect to Wi-Fi or cellular data, then try again."
    case .unreachable:
      "Wake your Mac, open Atelier and check Tailscale on both devices, then try again."
    case .tlsFailure:
      "In the Tailscale admin console, turn on MagicDNS and HTTPS certificates, then try again. "
        + "The first connection can take up to a minute."
    case .unauthorized:
      "Re-pair with the code shown in Atelier's Gallery app settings."
    case .forbidden:
      "Make sure this device uses the same Tailscale account as your Mac."
    case .galleryDisabled:
      "On your Mac, open Atelier's Settings > Agents and turn on Gallery app."
    case .notFound:
      "Go back and refresh."
    case .busy:
      "Wait a moment, then try again."
    case .incompatibleAPI where isOtherAPI:
      "Check the address, then pair again with the code shown in Atelier's Gallery app settings."
    case .incompatibleAPI:
      "Update Atelier and Atelier Gallery to their latest versions."
    case .badRequest, .server, .invalidResponse:
      "Try again. If it keeps happening, update Atelier and Atelier Gallery."
    case .storageFailure:
      "Free some space on this device, then try again."
    case .preparationTimedOut:
      "Try again in a few minutes. The Mac keeps working on the video."
    case .downloadInterrupted:
      "Check that this device is connected, then try again."
    }
  }

  /// Maps an HTTP error status. 401 and 403 from the server's header gate may come with an empty body.
  /// `notFoundMeansDisabled` is for routes that exist whenever the gallery is on, so a 404 there means it's off.
  init(status: Int, body: Data, retryAfter: String?, notFoundMeansDisabled: Bool, now: Date = .now) {
    let detail = try? GalleryJSON.decoder().decode(APIErrorBody.self, from: body).error
    let message = detail?.message ?? ""
    switch status {
    case 400:
      self = .badRequest(message)
    case 401:
      self = .unauthorized
    case 403:
      self = .forbidden
    case 404 where notFoundMeansDisabled:
      self = .galleryDisabled
    case 404:
      self = .notFound(code: detail?.code ?? "not_found")
    case 503:
      self = .busy(retryAfter: RetryAfter.parse(retryAfter, now: now))
    default:
      self = .server(status: status, message: message)
    }
  }

  /// Maps a transport failure. Cancellation comes back as `CancellationError`, never as a `GalleryError`.
  static func mapTransport(_ error: any Error) -> any Error {
    if error is CancellationError || error is GalleryError { return error }
    guard let urlError = error as? URLError else {
      return GalleryError.invalidResponse(error.localizedDescription)
    }
    switch urlError.code {
    case .cancelled:
      return CancellationError()
    case .cannotFindHost, .dnsLookupFailed:
      return GalleryError.notOnTailnet
    case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
      .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .clientCertificateRejected,
      .clientCertificateRequired, .appTransportSecurityRequiresSecureConnection:
      return GalleryError.tlsFailure
    case .badServerResponse, .cannotParseResponse, .cannotDecodeContentData, .cannotDecodeRawData,
      .zeroByteResource, .httpTooManyRedirects, .redirectToNonExistentLocation:
      return GalleryError.invalidResponse(urlError.localizedDescription)
    case .cannotCreateFile, .cannotWriteToFile, .cannotMoveFile:
      return GalleryError.storageFailure(urlError.localizedDescription)
    default:
      return GalleryError.unreachable(urlError.code)
    }
  }
}
