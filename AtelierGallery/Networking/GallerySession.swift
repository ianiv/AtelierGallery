import Foundation

nonisolated enum GallerySession {
  static let requestTimeout: TimeInterval = 20
  /// The first request after Tailscale issues a certificate can take much longer than usual.
  static let infoTimeout: TimeInterval = 30
  static let originalTimeout: TimeInterval = 120

  static let shared = URLSession(configuration: makeConfiguration())

  /// One shared configuration: the server speaks HTTP/1.1 with keep-alive, so the connection limit is the parallelism.
  static func makeConfiguration(protocolClasses: [AnyClass] = []) -> URLSessionConfiguration {
    let configuration = URLSessionConfiguration.default
    configuration.urlCache = nil
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    configuration.httpCookieStorage = nil
    configuration.httpShouldSetCookies = false
    configuration.httpMaximumConnectionsPerHost = 6
    configuration.waitsForConnectivity = false
    configuration.timeoutIntervalForRequest = requestTimeout
    var classes = protocolClasses
    #if DEBUG
    classes.append(DemoURLProtocol.self)
    #endif
    configuration.protocolClasses = classes + (configuration.protocolClasses ?? [])
    return configuration
  }
}
