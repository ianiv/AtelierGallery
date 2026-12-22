#if DEBUG
import Foundation
import Synchronization

/// Serves `DemoServer` for requests to the demo host; every other request passes through untouched.
nonisolated final class DemoURLProtocol: URLProtocol {
  private let work = Mutex<Task<Void, Never>?>(nil)

  override static func canInit(with request: URLRequest) -> Bool {
    request.url?.host()?.lowercased() == DemoFixtures.host
  }

  override static func canonicalRequest(for request: URLRequest) -> URLRequest {
    request
  }

  override func startLoading() {
    let request = request
    let server = DemoServer.shared
    let loader = LoaderBox(loader: self)
    let task = Task {
      try? await Task.sleep(for: server.effectiveLatency)
      guard !Task.isCancelled else { return }
      let result: Result<DemoResponse, URLError>
      do throws(URLError) {
        result = .success(try await server.respond(to: request))
      } catch {
        result = .failure(error)
      }
      if case .success(let response) = result, response.renderTime > .zero {
        try? await Task.sleep(for: response.renderTime)
        guard !Task.isCancelled else { return }
      }
      await loader.loader.deliver(result, for: request)
    }
    work.withLock { $0 = task }
  }

  override func stopLoading() {
    work.withLock {
      $0?.cancel()
      $0 = nil
    }
  }

  private func deliver(_ result: Result<DemoResponse, URLError>, for request: URLRequest) async {
    switch result {
    case .failure(let error):
      client?.urlProtocol(self, didFailWithError: error)
    case .success(let demo):
      var headers = demo.headers
      headers["Content-Length"] = String(demo.body.count)
      guard let url = request.url,
        let response = HTTPURLResponse(url: url, statusCode: demo.status, httpVersion: "HTTP/1.1", headerFields: headers)
      else {
        client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
        return
      }
      client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      let chunks = demo.transferTime > .zero ? 20 : 1
      let chunkSize = max((demo.body.count + chunks - 1) / chunks, 1)
      var offset = 0
      while offset < demo.body.count {
        if offset > 0 {
          try? await Task.sleep(for: demo.transferTime / chunks)
          if Task.isCancelled { return }
        }
        let end = min(offset + chunkSize, demo.body.count)
        client?.urlProtocol(self, didLoad: demo.body.subdata(in: offset..<end))
        offset = end
      }
      client?.urlProtocolDidFinishLoading(self)
    }
  }
}

/// URLProtocol is explicitly non-Sendable, but a loading protocol may finish from any thread through its client.
private nonisolated struct LoaderBox: @unchecked Sendable {
  let loader: DemoURLProtocol
}
#endif
