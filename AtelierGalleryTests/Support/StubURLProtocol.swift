import Foundation
import Synchronization

@testable import AtelierGallery

nonisolated struct StubResponse: Sendable {
  var status: Int
  var headers: [String: String] = [:]
  var body = Data()
  /// When set, the body is sent in pieces of this many bytes, awaiting `betweenChunks` after each piece but the last.
  var chunkSize: Int?
  var betweenChunks: (@Sendable () async -> Void)?
  /// When set, only this many bytes of the body are sent before the connection drops, as a server going away would.
  var cutOffAfter: Int?

  static func json(_ text: String, status: Int = 200, headers: [String: String] = [:]) -> StubResponse {
    var headers = headers
    headers["Content-Type"] = "application/json"
    return StubResponse(status: status, headers: headers, body: Data(text.utf8))
  }
}

/// Serves canned responses per host. Each test uses its own random host, so tests can run in parallel.
nonisolated final class StubURLProtocol: URLProtocol {
  typealias Handler = @Sendable (URLRequest) async throws -> StubResponse

  private struct Registration {
    var handler: Handler
    var requests: [URLRequest] = []
  }

  private static let registry = Mutex<[String: Registration]>([:])
  private let work = Mutex<Task<Void, Never>?>(nil)

  static func register(host: String, handler: @escaping Handler) {
    registry.withLock { $0[host] = Registration(handler: handler) }
  }

  static func unregister(host: String) {
    _ = registry.withLock { $0.removeValue(forKey: host) }
  }

  static func requests(host: String) -> [URLRequest] {
    registry.withLock { $0[host]?.requests ?? [] }
  }

  /// A request's body, which reaches a URL protocol as a stream rather than as `httpBody`. Reads the stream.
  static func body(of request: URLRequest) -> Data {
    if let body = request.httpBody { return body }
    guard let stream = request.httpBodyStream else { return Data() }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 1024)
    while stream.hasBytesAvailable {
      let count = stream.read(&buffer, maxLength: buffer.count)
      guard count > 0 else { break }
      data.append(buffer, count: count)
    }
    return data
  }

  override static func canInit(with request: URLRequest) -> Bool {
    guard let host = request.url?.host() else { return false }
    return registry.withLock { $0[host] != nil }
  }

  override static func canonicalRequest(for request: URLRequest) -> URLRequest {
    request
  }

  override func startLoading() {
    let request = request
    guard let host = request.url?.host(),
      let handler = Self.registry.withLock({ registry -> Handler? in
        registry[host]?.requests.append(request)
        return registry[host]?.handler
      })
    else {
      client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
      return
    }
    let loader = LoaderBox(loader: self)
    let task = Task {
      do {
        let response = try await handler(request)
        guard !Task.isCancelled else { return }
        await loader.loader.deliver(response, for: request)
      } catch {
        guard !Task.isCancelled else { return }
        loader.loader.client?.urlProtocol(loader.loader, didFailWithError: (error as? URLError) ?? URLError(.unknown))
      }
    }
    work.withLock { $0 = task }
  }

  override func stopLoading() {
    work.withLock {
      $0?.cancel()
      $0 = nil
    }
  }

  private func deliver(_ stub: StubResponse, for request: URLRequest) async {
    var headers = stub.headers
    headers["Content-Length"] = String(stub.body.count)
    guard let url = request.url,
      let response = HTTPURLResponse(url: url, statusCode: stub.status, httpVersion: "HTTP/1.1", headerFields: headers)
    else { return }
    if (300..<400).contains(stub.status), let location = stub.headers["Location"], let target = URL(string: location) {
      client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
    }
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    var remaining = stub.cutOffAfter.map { stub.body.prefix($0) } ?? stub.body[...]
    while !remaining.isEmpty {
      let chunk = remaining.prefix(stub.chunkSize ?? remaining.count)
      remaining = remaining.dropFirst(chunk.count)
      client?.urlProtocol(self, didLoad: Data(chunk))
      if !remaining.isEmpty, let betweenChunks = stub.betweenChunks {
        await betweenChunks()
        guard !Task.isCancelled else { return }
      }
    }
    if stub.cutOffAfter != nil {
      client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
      return
    }
    client?.urlProtocolDidFinishLoading(self)
  }
}

/// URLProtocol is explicitly non-Sendable, but a loading protocol may finish from any thread through its client.
private nonisolated struct LoaderBox: @unchecked Sendable {
  let loader: StubURLProtocol
}

/// A stubbed gallery server on a unique host, with a client and session wired to it.
nonisolated final class StubServer: Sendable {
  let host = "\(UUID().uuidString.lowercased()).stub.invalid"
  let session: URLSession
  let token = "c3R1Yi10b2tlbg"

  init(handler: @escaping StubURLProtocol.Handler) {
    session = URLSession(configuration: GallerySession.makeConfiguration(protocolClasses: [StubURLProtocol.self]))
    StubURLProtocol.register(host: host, handler: handler)
  }

  deinit {
    StubURLProtocol.unregister(host: host)
    session.invalidateAndCancel()
  }

  var baseURL: URL { URL(string: "https://\(host)/gallery/v1")! }
  var endpoint: GalleryEndpoint { GalleryEndpoint(baseURL: baseURL, token: token) }
  var client: GalleryClient { GalleryClient(endpoint: endpoint, session: session) }
  var requests: [URLRequest] { StubURLProtocol.requests(host: host) }
}
