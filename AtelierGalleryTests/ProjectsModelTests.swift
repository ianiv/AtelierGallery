import Foundation
import Synchronization
import Testing

@testable import AtelierGallery

@MainActor
struct ProjectsModelTests {
  private let cacheRoot = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
  private let serverID = UUID()

  private func context(_ server: StubServer) -> GalleryContext {
    GalleryContext(serverID: serverID, endpoint: server.endpoint, session: server.session, cacheRoot: cacheRoot)
  }

  @Test func loadsProjects() async {
    let server = StubServer { _ in .json(Fixtures.projects) }
    let model = ProjectsModel(context: context(server))
    await model.load()
    #expect(model.loadState == .loaded)
    #expect(model.projects.map(\.name) == ["Portraits", "Café", "Empty"])
    #expect(!model.isShowingSnapshot)
  }

  @Test func offlineFallsBackToTheLastList() async {
    let online = StubServer { _ in .json(Fixtures.projects) }
    await ProjectsModel(context: context(online)).load()

    let offline = StubServer { _ in throw URLError(.cannotFindHost) }
    let model = ProjectsModel(context: context(offline))
    await model.load()
    #expect(model.projects.count == 3)
    #expect(model.isShowingSnapshot)
    #expect(model.error == .notOnTailnet)
  }

  @Test func failureWithNothingCachedLeavesTheListEmpty() async {
    let server = StubServer { _ in StubResponse(status: 403) }
    let model = ProjectsModel(context: context(server))
    await model.load()
    #expect(model.projects.isEmpty)
    #expect(model.error == .forbidden)
  }

  @Test func refreshReplacesTheList() async {
    let calls = Mutex(0)
    let server = StubServer { _ in
      let call = calls.withLock {
        $0 += 1
        return $0
      }
      return .json(call == 1 ? Fixtures.projects : #"{"projects":[]}"#)
    }
    let model = ProjectsModel(context: context(server))
    await model.load()
    await model.refresh()
    #expect(model.projects.isEmpty)
    #expect(model.loadState == .loaded)
  }
}
