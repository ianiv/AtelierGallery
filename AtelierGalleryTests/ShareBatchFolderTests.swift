import Foundation
import Testing

@testable import AtelierGallery

@Suite struct ShareBatchFolderTests {
  private let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)

  private func file(_ name: String, in folder: String) throws -> OriginalFile {
    let directory = root.appending(component: folder)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let url = directory.appending(component: name)
    try Data(name.utf8).write(to: url)
    return OriginalFile(url: url, filename: name, isPoster: false)
  }

  @Test func numbersNamesThatAreTaken() {
    #expect(ShareBatchFolder.uniqueName("a.png", taken: []) == "a.png")
    #expect(ShareBatchFolder.uniqueName("a.png", taken: ["a.png"]) == "a 2.png")
    #expect(ShareBatchFolder.uniqueName("A.PNG", taken: ["a.png", "a 2.png"]) == "A 3.PNG")
    #expect(ShareBatchFolder.uniqueName("clip", taken: ["clip"]) == "clip 2")
    #expect(ShareBatchFolder.uniqueName("", taken: []) == "Shared file")
  }

  @Test func clonesFilesInOrderUnderUniqueNames() throws {
    let files = [try file("Portraits.png", in: "x"), try file("Portraits.png", in: "y"), try file("clip.mp4", in: "z")]
    let folder = ShareBatchFolder(root: root.appending(component: "Share"))
    let urls = try folder.add(files)
    #expect(urls.map(\.lastPathComponent) == ["Portraits.png", "Portraits 2.png", "clip.mp4"])
    #expect(try Data(contentsOf: urls[1]) == Data("Portraits.png".utf8))
    try FileManager.default.removeItem(at: files[0].url)
    #expect(FileManager.default.fileExists(atPath: urls[0].path()), "A clone outlives the cached file")
    folder.remove()
    #expect(!FileManager.default.fileExists(atPath: folder.url.path()))
  }

  @Test func sweepRemovesOnlyFoldersFromBeforeLaunch() async throws {
    let shareRoot = root.appending(component: "Share")
    let launch = Date.now
    let old = ShareBatchFolder(root: shareRoot)
    _ = try old.add([try file("old.png", in: "a")])
    var created = URLResourceValues()
    created.creationDate = launch.addingTimeInterval(-60)
    var oldURL = old.url
    try oldURL.setResourceValues(created)
    let new = ShareBatchFolder(root: shareRoot)
    _ = try new.add([try file("new.png", in: "b")])
    await ShareBatchFolder.sweep(root: shareRoot, madeBefore: launch)
    #expect(!FileManager.default.fileExists(atPath: old.url.path()))
    #expect(FileManager.default.fileExists(atPath: new.url.path()))
  }
}
