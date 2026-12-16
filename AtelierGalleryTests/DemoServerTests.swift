import Foundation
import Testing

@testable import AtelierGallery

/// Runs the real client against the demo server, so the demo stays faithful to the contract.
struct DemoServerTests {
  /// Keeps the stub server, and so its session, alive for as long as the client is used.
  private struct Harness {
    let stub: StubServer
    let client: GalleryClient
  }

  private func harness(_ scenario: DemoScenario = .normal) -> Harness {
    let server = DemoServer(scenario: scenario, latency: .zero)
    let stub = StubServer { request in
      var request = request
      var components = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
      components?.host = DemoFixtures.host
      request.url = components?.url
      let response = try server.respond(to: request)
      return StubResponse(status: response.status, headers: response.headers, body: response.body)
    }
    let endpoint = GalleryEndpoint(baseURL: stub.baseURL, token: DemoFixtures.token)
    return Harness(stub: stub, client: GalleryClient(endpoint: endpoint, session: stub.session))
  }

  @Test func pagesThroughEveryImageOnce() async throws {
    let harness = harness()
    let client = harness.client
    let projects = try await client.projects()
    let lira = try #require(projects.first { $0.isCurrent })
    var seen = Set<ImageID>()
    var cursor: String?
    var pages = 0
    repeat {
      let page = try await client.images(in: lira.id, cursor: cursor, limit: 500)
      #expect(page.total == 3000)
      for image in page.images { #expect(seen.insert(image.id).inserted) }
      cursor = page.nextCursor
      pages += 1
    } while cursor != nil && pages < 20
    #expect(seen.count == 3000)
    #expect(pages == 6)
  }

  @Test func reportsMissingCountsAndEmptyProjects() async throws {
    let harness = harness()
    let projects = try await harness.client.projects()
    #expect(projects.count == 4)
    #expect(projects.contains { $0.imageCount == nil })
    let empty = try #require(projects.first { $0.imageCount == 0 })
    #expect(empty.coverImageID == nil)
    #expect(try await harness.client.images(in: empty.id).images.isEmpty)
  }

  @Test(arguments: [
    (DemoScenario.unauthorized, GalleryError.unauthorized),
    (.forbidden, .forbidden),
    (.galleryOff, .galleryDisabled),
    (.oldAPI, .incompatibleAPI(api: "atelier-gallery", version: 2)),
    (.offline, .notOnTailnet),
  ])
  func scenariosMapToErrors(scenario: DemoScenario, expected: GalleryError) async {
    let harness = harness(scenario)
    await #expect(throws: expected) { _ = try await harness.client.info() }
  }

  @Test func galleryOffScenarioDisablesTheProjectList() async {
    let harness = harness(.galleryOff)
    await #expect(throws: GalleryError.galleryDisabled) { _ = try await harness.client.projects() }
  }

  @Test func busyScenarioAffectsOnlyOriginals() async throws {
    let harness = harness(.busy)
    let project = try #require(try await harness.client.projects().first)
    let cover = try #require(project.coverImageID)
    _ = try await harness.client.thumbnailData(cover, in: project.id, size: .small)
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    await #expect(throws: GalleryError.busy(retryAfter: .seconds(2))) {
      _ = try await harness.client.downloadOriginal(cover, in: project.id, into: directory)
    }
  }

  @Test func busyOriginalScenarioRefusesEachOriginalTwice() async throws {
    let harness = harness(.busyOriginal)
    let project = try #require(try await harness.client.projects().first)
    let cover = try #require(project.coverImageID)
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    for _ in 0..<DemoServer.busyOriginalRefusals {
      await #expect(throws: GalleryError.busy(retryAfter: .seconds(1))) {
        _ = try await harness.client.downloadOriginal(cover, in: project.id, into: directory)
      }
    }
    let file = try await harness.client.downloadOriginal(cover, in: project.id, into: directory)
    #expect(file.filename.hasSuffix(".png"))
  }

  @Test func flakyOriginalScenarioOutlastsTheStoresRetries() async throws {
    let harness = harness(.flakyOriginal)
    let project = try #require(try await harness.client.projects().first)
    let cover = try #require(project.coverImageID)
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    for _ in 0...OriginalStore.maxRetries {
      await #expect(throws: GalleryError.busy(retryAfter: .seconds(1))) {
        _ = try await harness.client.downloadOriginal(cover, in: project.id, into: directory)
      }
    }
    let file = try await harness.client.downloadOriginal(cover, in: project.id, into: directory)
    #expect(file.filename.hasSuffix(".png"))
  }

  @Test func pagesOfflineScenarioFailsOnlyImagePages() async throws {
    let harness = harness(.pagesOffline)
    let project = try #require(try await harness.client.projects().first)
    await #expect(throws: GalleryError.unreachable(.timedOut)) { _ = try await harness.client.images(in: project.id) }
  }

  @Test func rejectsTheWrongToken() async {
    let server = DemoServer(scenario: .normal, latency: .zero)
    var request = URLRequest(url: DemoFixtures.baseURL.appending(component: "info"))
    request.setValue("Bearer wrong", forHTTPHeaderField: "Authorization")
    #expect((try? server.respond(to: request))?.status == 401)
  }
}
