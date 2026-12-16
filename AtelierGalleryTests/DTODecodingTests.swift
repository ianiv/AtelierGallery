import Foundation
import Testing

@testable import AtelierGallery

struct DTODecodingTests {
  private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
    try GalleryJSON.decoder().decode(type, from: Data(json.utf8))
  }

  @Test func decodesServerInfo() throws {
    let info = try decode(ServerInfo.self, Fixtures.info)
    #expect(info.api == "atelier-gallery")
    #expect(info.version == 1)
    #expect(info.serverName == "Studio Mac")
    #expect(info.appVersion == "3.4.1")
    #expect(info.thumbnailSizes == ["small", "large"])
    #expect(info.capabilities.isEmpty)
    #expect(!info.supportsRating)
  }

  @Test func decodesCapabilities() throws {
    let json = Fixtures.info.replacingOccurrences(of: #""thumbnail_sizes""#, with: #""capabilities":["rating","later"],"thumbnail_sizes""#)
    let info = try decode(ServerInfo.self, json)
    #expect(info.capabilities == ["rating", "later"])
    #expect(info.supportsRating)
  }

  @Test func decodesProjectsWithNullAndMissingOptionals() throws {
    let projects = try decode(ProjectList.self, Fixtures.projects).projects
    #expect(projects.count == 3)
    #expect(projects[0].id == ProjectID("TGlyYQ"))
    #expect(projects[0].isCurrent)
    #expect(projects[0].imageCount == 3000)
    #expect(projects[0].coverImageID == ImageID("4211"))
    #expect(projects[1].imageCount == nil)
    #expect(projects[1].coverImageID == nil)
    #expect(projects[2].imageCount == nil)
  }

  @Test func acceptsDatesWithAndWithoutFractionalSeconds() throws {
    let projects = try decode(ProjectList.self, Fixtures.projects).projects
    #expect(projects[0].lastModified == Date(timeIntervalSince1970: 1_797_244_200))
    #expect(abs(projects[1].lastModified.timeIntervalSince1970 - 1_796_112_000.125) < 0.001)
    let image = try decode(GalleryImage.self, Fixtures.image)
    #expect(abs(image.createdAt.timeIntervalSince1970 - 1_797_244_198.123) < 0.001)
  }

  @Test func decodesImagePageWithVideo() throws {
    let page = try decode(ImagePage.self, Fixtures.page)
    #expect(page.total == 3000)
    #expect(page.nextCursor == "djE6MTc5NzAwMDAwMDAwMDAwMDo0MjEw")
    #expect(page.images.map(\.id) == [ImageID("4211"), ImageID("4210")])
    let image = page.images[0]
    #expect(image.kind == .image)
    #expect(image.width == 832 && image.height == 1216)
    #expect(image.video == nil)
    let video = page.images[1]
    #expect(video.kind == .video)
    #expect(video.isVideo)
    #expect(video.negativePrompt == "blur")
    #expect(video.video == VideoInfo(durationSeconds: 4.5, frameCount: 108, fps: 24, imported: true))
  }

  @Test func unknownKindDecodesAsImage() throws {
    let json = Fixtures.image.replacingOccurrences(of: #""kind":"image""#, with: #""kind":"hologram""#)
    #expect(try decode(GalleryImage.self, json).kind == .image)
  }

  @Test func lastPageHasNoCursor() throws {
    let page = try decode(ImagePage.self, #"{"images":[],"next_cursor":null,"total":0}"#)
    #expect(page.nextCursor == nil)
    #expect(page.images.isEmpty)
  }

  @Test func decodesErrorBody() throws {
    let body = try decode(APIErrorBody.self, Fixtures.error("image_not_found", "No such image"))
    #expect(body.error.code == "image_not_found")
    #expect(body.error.message == "No such image")
  }

  @Test func encodedProjectsRoundTrip() throws {
    let projects = try decode(ProjectList.self, Fixtures.projects)
    let data = try GalleryJSON.encoder().encode(projects)
    #expect(try GalleryJSON.decoder().decode(ProjectList.self, from: data) == projects)
  }

  @Test func decodesTheProjectName() {
    #expect(ProjectID("TGlyYSBQb3J0cmFpdHM").name == "Lira Portraits")
    #expect(ProjectID("Q2Fmw6k").name == "Café")
  }
}
