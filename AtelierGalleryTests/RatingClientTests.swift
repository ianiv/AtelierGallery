import Foundation
import Synchronization
import Testing

@testable import AtelierGallery

struct RatingClientTests {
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

  @Test func putsTheRatingAsJSONAndDecodesTheImage() async throws {
    let body = Mutex(Data())
    let server = StubServer { request in
      body.withLock { $0 = StubURLProtocol.body(of: request) }
      return .json(Fixtures.image)
    }
    let image = try await server.client.setRating(4, for: ImageID("4211"), in: ProjectID("UG9ydHJhaXRz"))
    #expect(image.id == ImageID("4211"))
    #expect(image.rating == 4)
    let request = try #require(server.requests.first)
    #expect(request.httpMethod == "PUT")
    #expect(request.url?.path() == "/gallery/v1/projects/UG9ydHJhaXRz/images/4211/rating")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(server.token)")
    #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
    let sent = try JSONSerialization.jsonObject(with: body.withLock { $0 }) as? [String: Int]
    #expect(sent == ["rating": 4])
  }

  @Test func clearingSendsZero() async throws {
    let body = Mutex(Data())
    let server = StubServer { request in
      body.withLock { $0 = StubURLProtocol.body(of: request) }
      return .json(Fixtures.video)
    }
    _ = try await server.client.setRating(0, for: ImageID("4210"), in: ProjectID("UG9ydHJhaXRz"))
    #expect(String(bytes: body.withLock { $0 }, encoding: .utf8) == #"{"rating":0}"#)
  }

  @Test func mapsTheRatingErrors() async {
    let image = ImageID("4211")
    let project = ProjectID("UG9ydHJhaXRz")
    let forbidden = StubServer { _ in StubResponse(status: 403) }
    await expectError(.forbidden) { _ = try await forbidden.client.setRating(3, for: image, in: project) }
    let gone = StubServer { _ in .json(Fixtures.error("project_not_found"), status: 404) }
    await expectError(.notFound(code: "project_not_found")) { _ = try await gone.client.setRating(3, for: image, in: project) }
    let missing = StubServer { _ in .json(Fixtures.error("image_not_found"), status: 404) }
    await expectError(.notFound(code: "image_not_found")) { _ = try await missing.client.setRating(3, for: image, in: project) }
    let loading = StubServer { _ in .json(Fixtures.error("busy"), status: 503, headers: ["Retry-After": "1"]) }
    await expectError(.busy(retryAfter: .seconds(1))) { _ = try await loading.client.setRating(3, for: image, in: project) }
    let bad = StubServer { _ in .json(Fixtures.error("bad_request", "rating must be 0...5"), status: 400) }
    await expectError(.badRequest("rating must be 0...5")) { _ = try await bad.client.setRating(3, for: image, in: project) }
    let tooLarge = StubServer { _ in StubResponse(status: 413) }
    await expectError(.server(status: 413, message: "")) { _ = try await tooLarge.client.setRating(3, for: image, in: project) }
  }
}
