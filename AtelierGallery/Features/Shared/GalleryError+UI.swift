import Foundation

extension GalleryError {
  var symbolName: String {
    switch self {
    case .notOnTailnet: "network.slash"
    case .unreachable, .downloadInterrupted: "wifi.exclamationmark"
    case .tlsFailure: "lock.trianglebadge.exclamationmark"
    case .unauthorized: "lock.slash"
    case .forbidden: "hand.raised"
    case .galleryDisabled: "eye.slash"
    case .busy: "hourglass"
    case .incompatibleAPI: "arrow.triangle.2.circlepath"
    case .notFound: "questionmark.folder"
    case .preparationTimedOut: "clock.badge.exclamationmark"
    case .badRequest, .server, .invalidResponse, .storageFailure: "exclamationmark.triangle"
    }
  }
}
