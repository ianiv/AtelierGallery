import Foundation
import Testing
import UniformTypeIdentifiers

@testable import AtelierGallery

struct OriginalPNGTests {
  /// base64url of "Lira Portraits".
  private let project = ProjectID("TGlyYSBQb3J0cmFpdHM")

  private func makeStore(_ server: FakeOriginals = FakeOriginals()) -> OriginalStore {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    return OriginalStore(cache: OriginalCache(directory: directory)) { key, folder, progress in
      try await server.download(key, into: folder, progress: progress)
    }
  }

  @Test func suggestsTheProjectAndSeedBeforeDownloading() {
    let png = OriginalPNG(image: FakeProject.image(42), project: project, cached: nil, store: makeStore())
    #expect(png.filename == "Lira Portraits 42.png")
  }

  @Test func suggestsTheServersFilenameOnceCached() {
    let cached = OriginalFile(url: URL(filePath: "/tmp/x.png"), filename: "Lira Portraits 30-42.png", isPoster: false)
    let png = OriginalPNG(image: FakeProject.image(42), project: project, cached: cached, store: makeStore())
    #expect(png.filename == "Lira Portraits 30-42.png")
  }

  @Test func fallsBackToTheImageIDWithoutAProjectName() {
    let image = FakeProject.image(7)
    let png = OriginalPNG(image: image, project: ProjectID("!"), cached: nil, store: makeStore())
    #expect(png.filename == "\(image.id.rawValue)-7.png")
  }

  @Test func exportsThePNGFromTheStore() async throws {
    let server = FakeOriginals()
    let png = OriginalPNG(image: FakeProject.image(1), project: project, cached: nil, store: makeStore(server))
    #expect(OriginalPNG.exportedContentTypes() == [.png])
    #expect(try await png.exported(as: .png) == FakeOriginals.body)
    #expect(server.stats.started == 1)
  }

  @Test func decodesTheProjectName() {
    #expect(project.name == "Lira Portraits")
    #expect(ProjectID("Q2Fmw6k").name == "Café")
  }
}
