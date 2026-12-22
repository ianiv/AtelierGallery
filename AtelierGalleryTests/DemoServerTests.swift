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
      let response = try await server.respond(to: request)
      return StubResponse(status: response.status, headers: response.headers, body: response.body)
    }
    let endpoint = GalleryEndpoint(baseURL: stub.baseURL, token: DemoFixtures.token)
    return Harness(stub: stub, client: GalleryClient(endpoint: endpoint, session: stub.session))
  }

  @Test func pagesThroughEveryImageOnce() async throws {
    let harness = harness()
    let client = harness.client
    let projects = try await client.projects()
    let portraits = try #require(projects.first { $0.isCurrent })
    var seen = Set<ImageID>()
    var cursor: String?
    var pages = 0
    repeat {
      let page = try await client.images(in: portraits.id, cursor: cursor, limit: 500)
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

  @Test func aRatingPersistsInLaterResponses() async throws {
    let harness = harness()
    let project = try #require(try await harness.client.projects().first { $0.isCurrent })
    let first = try #require(try await harness.client.images(in: project.id, limit: 3).images.first)
    let target = first.rating == 5 ? 2 : 5
    let saved = try await harness.client.setRating(target, for: first.id, in: project.id)
    #expect(saved.rating == target)
    #expect(try await harness.client.image(first.id, in: project.id).rating == target)
    #expect(try await harness.client.images(in: project.id, limit: 3).images.first?.rating == target)
    #expect(try await harness.client.setRating(0, for: first.id, in: project.id).rating == 0)
  }

  @Test func advertisesRatingUnlessTheScenarioIsAnOlderMac() async throws {
    let current = harness()
    let older = harness(.noRating)
    #expect(try await current.client.info().supportsRating)
    #expect(try await !older.client.info().supportsRating)
  }

  @Test func ratingFailsScenarioRefusesRatings() async throws {
    let harness = harness(.ratingFails)
    let project = try #require(try await harness.client.projects().first)
    let cover = try #require(project.coverImageID)
    await #expect(throws: GalleryError.busy(retryAfter: .seconds(1))) {
      _ = try await harness.client.setRating(3, for: cover, in: project.id)
    }
  }

  @Test func allowsOnlyPutOnRatingsAndOnlyGetElsewhere() async throws {
    let server = DemoServer(scenario: .normal, latency: .zero)
    let project = DemoFixtures.projects[0]
    let image = DemoFixtures.imageID(at: 0, in: project)
    let imageURL = DemoFixtures.baseURL.appending(components: "projects", project.id.rawValue, "images", image.rawValue)
    func request(_ url: URL, _ method: String, body: String? = nil) -> URLRequest {
      var request = URLRequest(url: url)
      request.httpMethod = method
      request.httpBody = body.map { Data($0.utf8) }
      request.setValue("Bearer \(DemoFixtures.token)", forHTTPHeaderField: "Authorization")
      return request
    }
    let rating = imageURL.appending(component: "rating")
    let get = try await server.respond(to: request(rating, "GET"))
    #expect(get.status == 405)
    #expect(get.headers["Allow"] == "PUT")
    let put = try await server.respond(to: request(imageURL, "PUT", body: #"{"rating":3}"#))
    #expect(put.status == 405)
    #expect(put.headers["Allow"] == "GET, HEAD")
    #expect(try await server.respond(to: request(rating, "PUT", body: #"{"rating":2.5}"#)).status == 400)
    #expect(try await server.respond(to: request(rating, "PUT", body: #"{"rating":6}"#)).status == 400)
    #expect(try await server.respond(to: request(rating, "PUT", body: #"{"rating":true}"#)).status == 400)
    #expect(try await server.respond(to: request(rating, "PUT", body: #"{"rating":3}"#)).status == 200)
  }

  @Test func rejectsTheWrongToken() async {
    let server = DemoServer(scenario: .normal, latency: .zero)
    var request = URLRequest(url: DemoFixtures.baseURL.appending(component: "info"))
    request.setValue("Bearer wrong", forHTTPHeaderField: "Authorization")
    #expect((try? await server.respond(to: request))?.status == 401)
  }

  @Test func advertisesVideoUnlessTheScenarioIsAnOlderMac() async throws {
    let current = harness()
    let older = harness(.noVideo)
    #expect(try await current.client.info().supportsVideo)
    #expect(try await !older.client.info().supportsVideo)
  }

  @Test func videoIsPreparedThenServedWithAnImmutableETag() async throws {
    let harness = harness()
    let project = DemoFixtures.projects[0]
    let video = DemoFixtures.imageID(at: 16, in: project)
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    for answer in 1...DemoServer.videoPreparingAnswers {
      let response = try await harness.client.video(video, in: project.id, into: directory)
      let progress = Double(answer) / Double(DemoServer.videoPreparingAnswers + 1)
      #expect(response == .preparing(progress: progress, retryAfter: .seconds(1)))
    }
    let response = try await harness.client.video(video, in: project.id, into: directory)
    guard case .file(let file, let etag) = response else {
      Issue.record("Expected the file, got \(response)")
      return
    }
    #expect(etag == "\"v1-\(video.rawValue)-hevc\"")
    #expect(file.filename == "Portraits 16-\(DemoFixtures.image(at: 16, in: project).seed).mp4")
    #expect(try await harness.client.video(video, in: project.id, into: directory, ifNoneMatch: etag) == .notModified)
  }

  @Test func stillImagesAreNotVideos() async throws {
    let harness = harness()
    let project = DemoFixtures.projects[0]
    let still = DemoFixtures.imageID(at: 0, in: project)
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    await #expect(throws: GalleryError.notFound(code: "not_a_video")) {
      _ = try await harness.client.video(still, in: project.id, into: directory)
    }
  }

  @Test func videoFailsScenarioFailsTheEncode() async throws {
    let harness = harness(.videoFails)
    let project = DemoFixtures.projects[0]
    let video = DemoFixtures.imageID(at: 16, in: project)
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    guard case .preparing = try await harness.client.video(video, in: project.id, into: directory) else {
      Issue.record("Expected preparing first")
      return
    }
    await #expect(throws: GalleryError.server(status: 500, message: "The video couldn't be encoded.")) {
      _ = try await harness.client.video(video, in: project.id, into: directory)
    }
  }
}
