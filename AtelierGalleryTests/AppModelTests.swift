import Foundation
import Testing

@testable import AtelierGallery

@MainActor
struct AppModelTests {
  private let defaults = UserDefaults(suiteName: "AppModelTests.\(UUID().uuidString)")!
  private let cacheRoot = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)

  private func makeModel(session: URLSession = GallerySession.shared) -> AppModel {
    let connection = ConnectionStore(defaults: defaults, secrets: InMemorySecretStore(), cacheRoot: cacheRoot)
    return AppModel(connection: connection, session: session, cacheRoot: cacheRoot)
  }

  private func info() throws -> ServerInfo {
    try GalleryJSON.decoder().decode(ServerInfo.self, from: Data(Fixtures.info.utf8))
  }

  @Test func startsUnpaired() {
    let model = makeModel()
    #expect(model.context == nil)
    #expect(model.phase == .unpaired)
  }

  @Test func pairingLinksWaitForConfirmation() {
    let model = makeModel()
    model.handleOpenURL(DemoFixtures.pairingURL)
    #expect(model.pendingPairing == DemoFixtures.pairingLink)
    #expect(model.connection.server == nil)
  }

  @Test func aProjectGoneReturnsToTheRefreshedList() throws {
    let model = makeModel()
    let project = try GalleryJSON.decoder().decode(ProjectList.self, from: Data(Fixtures.projects.utf8)).projects[0]
    model.path = [.project(project), .viewer(project.id, start: ImageID("4211"))]
    model.projectWentAway(named: project.name)
    #expect(model.path.isEmpty)
    #expect(model.notice?.contains("Lira") == true)
    #expect(model.projectsReloadRequest == 1)
  }

  @Test func badLinksRaiseAnAlert() {
    let model = makeModel()
    model.handleOpenURL(URL(string: "ateliergallery://connect?v=9")!)
    #expect(model.linkError == .unsupportedVersion)
    #expect(model.pendingPairing == nil)
  }

  @Test func adoptingSwitchesToTheNewMac() throws {
    let model = makeModel()
    model.pendingPairing = DemoFixtures.pairingLink
    model.path = [.viewer(ProjectID("eA"), start: ImageID("1"))]
    try model.adopt(DemoFixtures.pairingLink, info: try info())
    #expect(model.context?.serverID == model.connection.server?.id)
    #expect(model.phase == .connected(try info()))
    #expect(model.connection.server?.lastAppVersion == "3.4.1")
    #expect(model.pendingPairing == nil)
    #expect(model.path.isEmpty)
  }

  @Test func verifyReportsFailures() async throws {
    let server = StubServer { _ in StubResponse(status: 401) }
    let model = makeModel(session: server.session)
    try model.adopt(PairingLink(name: "Stub", baseURL: server.baseURL, token: server.token), info: try info())
    await model.verify()
    #expect(model.connectionError == .unauthorized)
  }

  @Test func cancelledVerifyRestoresThePhase() async throws {
    let server = StubServer { _ in
      try await Task.sleep(for: .seconds(10))
      return StubResponse(status: 401)
    }
    let model = makeModel(session: server.session)
    try model.adopt(PairingLink(name: "Stub", baseURL: server.baseURL, token: server.token), info: try info())
    let task = Task { await model.verify() }
    task.cancel()
    await task.value
    #expect(model.phase == .connected(try info()))
  }

  @Test func adoptedMacIsNotVerifiedAgain() async throws {
    let server = StubServer { _ in .json(Fixtures.info) }
    let model = makeModel(session: server.session)
    try model.adopt(PairingLink(name: "Stub", baseURL: server.baseURL, token: server.token), info: try info())
    await model.verifyIfNeeded()
    #expect(server.requests.isEmpty)
    #expect(model.phase == .connected(try info()))
  }

  @Test func savedMacIsVerifiedOnLaunch() async throws {
    let server = StubServer { _ in .json(Fixtures.info) }
    let connection = ConnectionStore(defaults: defaults, secrets: InMemorySecretStore(), cacheRoot: cacheRoot)
    try connection.pair(PairingLink(name: "Stub", baseURL: server.baseURL, token: server.token))
    let model = AppModel(connection: connection, session: server.session, cacheRoot: cacheRoot)
    #expect(model.phase == .verifying)
    await model.verifyIfNeeded()
    #expect(server.requests.count == 1)
    #expect(model.phase == .connected(try info()))
  }

  @Test func disconnectReturnsToConnect() throws {
    let model = makeModel()
    try model.adopt(DemoFixtures.pairingLink, info: try info())
    model.isShowingServerSettings = true
    model.disconnect()
    #expect(model.context == nil)
    #expect(model.connection.server == nil)
    #expect(model.phase == .unpaired)
    #expect(!model.isShowingServerSettings)
  }

  @Test func pendingRouteOpensOnceTheProjectIsListed() throws {
    let model = makeModel()
    let projects = try GalleryJSON.decoder().decode(ProjectList.self, from: Data(Fixtures.projects.utf8)).projects
    model.pendingRoute = AppModel.PendingRoute(project: ProjectID("Q2Fmw6k"), image: ImageID("9"))
    model.openPendingRoute(in: [])
    #expect(model.path.isEmpty)
    model.openPendingRoute(in: projects)
    #expect(model.path == [.project(projects[1]), .viewer(ProjectID("Q2Fmw6k"), start: ImageID("9"))])
    #expect(model.pendingRoute == nil)
  }
}
