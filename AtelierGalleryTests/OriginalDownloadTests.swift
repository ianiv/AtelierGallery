import Foundation
import Synchronization
import Testing

@testable import AtelierGallery

struct OriginalDownloadTests {
  private let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)

  @Test func savesUnderTheExtendedFilename() async throws {
    let png = Data(repeating: 0xAB, count: 64 * 1024)
    let server = StubServer { _ in
      StubResponse(
        status: 200,
        headers: [
          "Content-Type": "image/png",
          "Content-Disposition": #"attachment; filename="Caf_ 3-42.png"; filename*=UTF-8''Caf%C3%A9%203-42.png"#,
        ],
        body: png
      )
    }
    let fractions = Mutex<[Double]>([])
    let file = try await server.client.downloadOriginal(ImageID("3"), in: ProjectID("Q2Fmw6k"), into: directory) { value in
      fractions.withLock { $0.append(value) }
    }
    #expect(file.filename == "Café 3-42.png")
    #expect(file.url == directory.appending(component: "Café 3-42.png"))
    #expect(!file.isPoster)
    #expect(try Data(contentsOf: file.url) == png)
    #expect(fractions.withLock { $0.last } == 1)
    #expect(server.requests.first?.value(forHTTPHeaderField: "Accept") == "image/png")
    #expect(server.requests.first?.url?.path() == "/gallery/v1/projects/Q2Fmw6k/images/3/original")
  }

  @Test func reportsProgressWhileDownloading() async throws {
    let png = Data((0..<(256 * 1024)).map { UInt8(truncatingIfNeeded: $0) })
    let fractions = Mutex<[Double]>([])
    let hasPartialProgress: @Sendable () -> Bool = {
      fractions.withLock { $0.contains { $0 > 0 && $0 < 1 } }
    }
    let server = StubServer { _ in
      var response = StubResponse(status: 200, headers: ["Content-Type": "image/png"], body: png)
      response.chunkSize = 64 * 1024
      response.betweenChunks = {
        for _ in 0..<500 where !hasPartialProgress() {
          try? await Task.sleep(for: .milliseconds(10))
        }
      }
      return response
    }
    let file = try await server.client.downloadOriginal(ImageID("3"), in: ProjectID("eA"), into: directory) { value in
      fractions.withLock { $0.append(value) }
    }
    #expect(try Data(contentsOf: file.url) == png)
    #expect(hasPartialProgress())
    #expect(fractions.withLock { $0.last } == 1)
  }

  @Test func marksVideoPostersAndFallsBackToTheImageID() async throws {
    let server = StubServer { _ in
      StubResponse(status: 200, headers: ["Content-Type": "image/png", "X-Atelier-Poster": "1"], body: Data([1, 2, 3]))
    }
    let file = try await server.client.downloadOriginal(ImageID("77"), in: ProjectID("eA"), into: directory)
    #expect(file.isPoster)
    #expect(file.filename == "77.png")
  }

  @Test func replacesAnExistingFile() async throws {
    let server = StubServer { _ in StubResponse(status: 200, body: Data([9])) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try Data([1, 1, 1]).write(to: directory.appending(component: "5.png"))
    let file = try await server.client.downloadOriginal(ImageID("5"), in: ProjectID("eA"), into: directory)
    #expect(try Data(contentsOf: file.url) == Data([9]))
  }

  @Test func busyMapsRetryAfter() async {
    let server = StubServer { _ in .json(Fixtures.error("busy"), status: 503, headers: ["Retry-After": "3"]) }
    await #expect(throws: GalleryError.busy(retryAfter: .seconds(3))) {
      _ = try await server.client.downloadOriginal(ImageID("5"), in: ProjectID("eA"), into: directory)
    }
  }

  @Test func missingImageMapsItsCode() async {
    let server = StubServer { _ in .json(Fixtures.error("image_not_found"), status: 404) }
    await #expect(throws: GalleryError.notFound(code: "image_not_found")) {
      _ = try await server.client.downloadOriginal(ImageID("5"), in: ProjectID("eA"), into: directory)
    }
  }
}
