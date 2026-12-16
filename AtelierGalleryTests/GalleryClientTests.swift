import Foundation
import Testing

@testable import AtelierGallery

struct GalleryClientTests {
  private func expectError(_ expected: GalleryError, _ operation: () async throws -> Void) async {
    do {
      try await operation()
      Issue.record("Expected \(expected), but the call succeeded")
    } catch let error as GalleryError {
      #expect(error == expected)
    } catch {
      Issue.record("Expected \(expected), got \(error)")
    }
  }

  @Test func sendsBearerTokenAndAcceptHeader() async throws {
    let server = StubServer { _ in .json(Fixtures.info) }
    let info = try await server.client.info()
    #expect(info.serverName == "Studio Mac")
    let request = try #require(server.requests.first)
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(server.token)")
    #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
    #expect(request.url?.path() == "/gallery/v1/info")
  }

  @Test func endpointDescriptionsNeverContainTheToken() {
    let endpoint = GalleryEndpoint(baseURL: URL(string: "https://mac.example.ts.net/gallery/v1")!, token: "secret-token")
    #expect(!endpoint.description.contains("secret-token"))
    #expect(!String(reflecting: endpoint).contains("secret-token"))
    var dumped = ""
    dump(endpoint, to: &dumped)
    #expect(!dumped.contains("secret-token"))
  }

  @Test func rejectsIncompatibleAPI() async {
    let server = StubServer { _ in .json(#"{"api":"atelier-gallery","version":2}"#) }
    await expectError(.incompatibleAPI(api: "atelier-gallery", version: 2)) { _ = try await server.client.info() }
  }

  @Test func rejectsOtherAPIs() async {
    let server = StubServer { _ in .json(#"{"status":"ok"}"#) }
    await expectError(.incompatibleAPI(api: "", version: 0)) { _ = try await server.client.info() }
    let error = GalleryError.incompatibleAPI(api: "", version: 0)
    #expect(error.isOtherAPI)
    #expect(error.explanation == "This server isn't an Atelier gallery.")
    #expect(!error.explanation.contains("version"))
    #expect(!GalleryError.incompatibleAPI(api: ServerInfo.expectedAPI, version: 2).isOtherAPI)
  }

  @Test func infoNotFoundMeansGalleryDisabled() async {
    let server = StubServer { _ in StubResponse(status: 404) }
    await expectError(.galleryDisabled) { _ = try await server.client.info() }
  }

  @Test func projectsNotFoundMeansGalleryDisabled() async {
    let bare = StubServer { _ in StubResponse(status: 404) }
    await expectError(.galleryDisabled) { _ = try await bare.client.projects() }
    let coded = StubServer { _ in .json(Fixtures.error("not_found", "Not found."), status: 404) }
    await expectError(.galleryDisabled) { _ = try await coded.client.projects() }
  }

  @Test func emptyBodied401And403() async {
    let unauthorized = StubServer { _ in StubResponse(status: 401) }
    await expectError(.unauthorized) { _ = try await unauthorized.client.projects() }
    let forbidden = StubServer { _ in StubResponse(status: 403) }
    await expectError(.forbidden) { _ = try await forbidden.client.info() }
  }

  @Test func notFoundCarriesTheErrorCode() async {
    let server = StubServer { _ in .json(Fixtures.error("project_not_found"), status: 404) }
    await expectError(.notFound(code: "project_not_found")) {
      _ = try await server.client.images(in: ProjectID("Z29uZQ"))
    }
    let bare = StubServer { _ in StubResponse(status: 404) }
    await expectError(.notFound(code: "not_found")) { _ = try await bare.client.images(in: ProjectID("eA")) }
  }

  @Test func badRequestAndServerErrorsCarryTheMessage() async {
    let bad = StubServer { _ in .json(Fixtures.error("bad_request", "Malformed cursor"), status: 400) }
    await expectError(.badRequest("Malformed cursor")) { _ = try await bad.client.images(in: ProjectID("eA"), cursor: "x") }
    let broken = StubServer { _ in .json(Fixtures.error("internal", "Boom"), status: 500) }
    await expectError(.server(status: 500, message: "Boom")) { _ = try await broken.client.projects() }
  }

  @Test(arguments: [("7", Duration.seconds(7)), ("Thu, 01 Jan 2099 00:00:00 GMT", nil)])
  func busyParsesRetryAfter(header: String, expected: Duration?) async throws {
    let server = StubServer { _ in .json(Fixtures.error("busy"), status: 503, headers: ["Retry-After": header]) }
    do {
      _ = try await server.client.thumbnailData(ImageID("1"), in: ProjectID("eA"), size: .small)
      Issue.record("Expected busy")
    } catch let GalleryError.busy(retryAfter) {
      let retryAfter = try #require(retryAfter)
      if let expected {
        #expect(retryAfter == expected)
      } else {
        #expect(retryAfter > .seconds(86_400))
      }
    }
  }

  @Test(arguments: [
    (URLError.Code.cannotFindHost, GalleryError.notOnTailnet),
    (.dnsLookupFailed, .notOnTailnet),
    (.timedOut, .unreachable(.timedOut)),
    (.cannotConnectToHost, .unreachable(.cannotConnectToHost)),
    (.networkConnectionLost, .unreachable(.networkConnectionLost)),
    (.notConnectedToInternet, .unreachable(.notConnectedToInternet)),
    (.serverCertificateUntrusted, .tlsFailure),
    (.secureConnectionFailed, .tlsFailure),
  ])
  func mapsTransportErrors(code: URLError.Code, expected: GalleryError) async {
    let server = StubServer { _ in throw URLError(code) }
    await expectError(expected) { _ = try await server.client.projects() }
  }

  @Test func cancellationIsNotAGalleryError() async {
    let server = StubServer { _ in
      try await Task.sleep(for: .seconds(10))
      return .json(Fixtures.projects)
    }
    let task = Task { try await server.client.projects() }
    try? await Task.sleep(for: .milliseconds(100))
    task.cancel()
    let result = await task.result
    #expect(throws: CancellationError.self) { try result.get() }
  }

  @Test func undecodableBodyIsInvalidResponse() async {
    let server = StubServer { _ in .json("<html>") }
    do {
      _ = try await server.client.projects()
      Issue.record("Expected a failure")
    } catch let error as GalleryError {
      if case .invalidResponse = error { return }
      Issue.record("Got \(error)")
    } catch {
      Issue.record("Got \(error)")
    }
  }

  @Test func refusesRedirects() async {
    let server = StubServer { request in
      if request.url?.path().hasSuffix("/projects") == true {
        return StubResponse(status: 302, headers: ["Location": "https://elsewhere.invalid/steal"])
      }
      return .json(Fixtures.projects)
    }
    await expectError(.server(status: 302, message: "")) { _ = try await server.client.projects() }
    #expect(server.requests.count == 1)
  }

  @Test func listsProjects() async throws {
    let server = StubServer { _ in .json(Fixtures.projects) }
    let projects = try await server.client.projects()
    #expect(projects.map(\.name) == ["Portraits", "Café", "Empty"])
    #expect(server.requests.first?.url?.path() == "/gallery/v1/projects")
  }

  @Test func pagesImagesWithCursorAndLimit() async throws {
    let server = StubServer { _ in .json(Fixtures.page) }
    let page = try await server.client.images(in: ProjectID("UG9ydHJhaXRz"), cursor: "djE6MTox", limit: 150)
    #expect(page.images.count == 2)
    let url = try #require(server.requests.first?.url)
    #expect(url.path() == "/gallery/v1/projects/UG9ydHJhaXRz/images")
    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    #expect(items.contains(URLQueryItem(name: "limit", value: "150")))
    #expect(items.contains(URLQueryItem(name: "cursor", value: "djE6MTox")))
  }

  @Test func clampsTheLimit() async throws {
    let server = StubServer { _ in .json(Fixtures.page) }
    _ = try await server.client.images(in: ProjectID("eA"), limit: 9_999)
    let url = try #require(server.requests.first?.url)
    #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value == "500")
  }

  @Test func fetchesOneImage() async throws {
    let server = StubServer { _ in .json(Fixtures.video) }
    let image = try await server.client.image(ImageID("4210"), in: ProjectID("UG9ydHJhaXRz"))
    #expect(image.isVideo)
    #expect(server.requests.first?.url?.path() == "/gallery/v1/projects/UG9ydHJhaXRz/images/4210")
  }

  @Test func fetchesThumbnailBytes() async throws {
    let jpeg = Data([0xFF, 0xD8, 0xFF, 0xD9])
    let server = StubServer { _ in StubResponse(status: 200, headers: ["Content-Type": "image/jpeg"], body: jpeg) }
    let data = try await server.client.thumbnailData(ImageID("4211"), in: ProjectID("UG9ydHJhaXRz"), size: .small)
    #expect(data == jpeg)
    let request = try #require(server.requests.first)
    #expect(request.url?.path() == "/gallery/v1/projects/UG9ydHJhaXRz/images/4211/thumbnail")
    #expect(request.url?.query() == "size=small")
    #expect(request.value(forHTTPHeaderField: "Accept") == "image/jpeg")
  }
}
