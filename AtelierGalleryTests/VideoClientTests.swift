import Foundation
import Synchronization
import Testing

@testable import AtelierGallery

struct VideoClientTests {
  private let project = ProjectID("UG9ydHJhaXRz")
  private let image = ImageID("4210")
  private let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
  nonisolated private static let movie = Data([0, 0, 0, 0x18]) + Data("ftypmp42".utf8) + Data(repeating: 7, count: 64)

  private func video(_ server: StubServer, etag: String? = nil) async throws -> VideoResponse {
    try await server.client.video(image, in: project, into: directory, ifNoneMatch: etag)
  }

  private func expectError(_ expected: GalleryError, from server: StubServer) async {
    do {
      _ = try await video(server)
      Issue.record("Expected \(expected), but the call succeeded")
    } catch let error as GalleryError {
      #expect(error == expected)
    } catch {
      Issue.record("Expected \(expected), got \(error)")
    }
  }

  @Test func downloadsTheFileWithTheServersNameAndETag() async throws {
    let server = StubServer { _ in
      StubResponse(
        status: 200,
        headers: [
          "Content-Type": "video/mp4",
          "ETag": #""v1-4210-hevc""#,
          "Content-Disposition": #"attachment; filename="Caf_ 3-7.mp4"; filename*=UTF-8''Caf%C3%A9%203-7.mp4"#,
        ],
        body: Self.movie
      )
    }
    let response = try await video(server)
    guard case .file(let file, let etag) = response else {
      Issue.record("Expected a file, got \(response)")
      return
    }
    #expect(file.filename == "Café 3-7.mp4")
    #expect(!file.isPoster)
    #expect(etag == #""v1-4210-hevc""#)
    #expect(try Data(contentsOf: file.url) == Self.movie)
    let request = try #require(server.requests.first)
    #expect(request.url?.path() == "/gallery/v1/projects/UG9ydHJhaXRz/images/4210/video")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(server.token)")
    #expect(request.value(forHTTPHeaderField: "If-None-Match") == nil)
  }

  @Test func namesAQuickTimeMovieWithoutADisposition() async throws {
    let server = StubServer { _ in StubResponse(status: 200, headers: ["Content-Type": "video/quicktime"], body: Self.movie) }
    guard case .file(let file, _) = try await video(server) else {
      Issue.record("Expected a file")
      return
    }
    #expect(file.filename == "4210.mov")
  }

  @Test func preparingCarriesProgressAndRetryAfter() async throws {
    let server = StubServer { _ in
      .json(#"{"status":"preparing","progress":0.4}"#, status: 202, headers: ["Retry-After": "3"])
    }
    #expect(try await video(server) == .preparing(progress: 0.4, retryAfter: .seconds(3)))
  }

  @Test func preparingWithoutProgressOrRetryAfter() async throws {
    let server = StubServer { _ in .json(#"{"status":"preparing","progress":null}"#, status: 202) }
    #expect(try await video(server) == .preparing(progress: nil, retryAfter: nil))
  }

  @Test func preparingProgressIsClamped() async throws {
    let server = StubServer { _ in .json(#"{"status":"preparing","progress":1.7}"#, status: 202) }
    #expect(try await video(server) == .preparing(progress: 1, retryAfter: nil))
  }

  @Test func preparingReportsNoDownloadProgress() async throws {
    let reported = LockedValues()
    let server = StubServer { _ in .json(#"{"status":"preparing","progress":0.5}"#, status: 202) }
    _ = try await server.client.video(image, in: project, into: directory) { reported.append($0) }
    #expect(reported.values.isEmpty)
  }

  @Test func notModifiedSendsTheETag() async throws {
    let server = StubServer { _ in StubResponse(status: 304) }
    #expect(try await video(server, etag: #""v1-4210-hevc""#) == .notModified)
    #expect(server.requests.first?.value(forHTTPHeaderField: "If-None-Match") == #""v1-4210-hevc""#)
  }

  @Test func stillImageIsNotAVideo() async {
    let server = StubServer { _ in .json(Fixtures.error("not_a_video", "Still image."), status: 404) }
    await expectError(.notFound(code: "not_a_video"), from: server)
    #expect(GalleryError.notFound(code: "not_a_video").explanation.contains("still image"))
  }

  @Test func busyCarriesRetryAfter() async {
    let server = StubServer { _ in .json(Fixtures.error("busy", "Queue full."), status: 503, headers: ["Retry-After": "4"]) }
    await expectError(.busy(retryAfter: .seconds(4)), from: server)
  }

  @Test func failedEncodeIsAServerError() async {
    let server = StubServer { _ in .json(Fixtures.error("internal", "The encode failed."), status: 500) }
    await expectError(.server(status: 500, message: "The encode failed."), from: server)
  }

  @Test func refusesRedirects() async {
    let server = StubServer { _ in StubResponse(status: 302, headers: ["Location": "https://elsewhere.invalid/steal"]) }
    await expectError(.server(status: 302, message: ""), from: server)
    #expect(server.requests.count == 1)
  }

  @Test func aConnectionLostPartWayIsAnInterruptedDownload() async {
    let server = StubServer { _ in
      var response = StubResponse(status: 200, headers: ["Content-Type": "video/mp4"], body: Self.movie)
      response.cutOffAfter = 20
      return response
    }
    await expectError(.downloadInterrupted, from: server)
    #expect(GalleryError.downloadInterrupted.isConnectivityProblem)
  }

  @Test func aConnectionLostBeforeTheFileIsStillUnreachable() async {
    let server = StubServer { _ in throw URLError(.networkConnectionLost) }
    await expectError(.unreachable(.networkConnectionLost), from: server)
  }

  @Test func reportsDownloadProgress() async throws {
    let reported = LockedValues()
    let server = StubServer { _ in
      StubResponse(status: 200, headers: ["Content-Type": "video/mp4"], body: Self.movie, chunkSize: 16) {
        try? await Task.sleep(for: .milliseconds(5))
      }
    }
    _ = try await server.client.video(image, in: project, into: directory) { reported.append($0) }
    #expect(reported.values.last == 1)
  }
}

nonisolated final class LockedValues: Sendable {
  private let storage = Mutex<[Double]>([])

  func append(_ value: Double) { storage.withLock { $0.append(value) } }
  var values: [Double] { storage.withLock { $0 } }
}
