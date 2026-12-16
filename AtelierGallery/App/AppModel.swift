import Foundation
import Observation

@Observable
final class AppModel {
  enum Phase: Equatable {
    case unpaired
    case verifying
    case connected(ServerInfo)
    case failed(GalleryError)
  }

  /// A project, and optionally an image in it, to open once the project list has loaded.
  struct PendingRoute: Hashable {
    let project: ProjectID
    let image: ImageID?
  }

  let connection: ConnectionStore
  let session: URLSession
  private(set) var context: GalleryContext?
  private(set) var phase: Phase = .unpaired
  var path: [Route] = []
  var pendingPairing: PairingLink?
  var linkError: PairingError?
  var isShowingServerSettings = false
  var isShowingConnect = false
  var pendingRoute: PendingRoute?
  /// A short message for the projects screen, such as why the app just returned there.
  var notice: String?
  /// Set by the viewer while its chrome is hidden. The status bar only follows the root view's preference.
  var hidesStatusBar = false
  /// Bumped when something on a pushed screen means the project list is out of date.
  private(set) var projectsReloadRequest = 0

  @ObservationIgnored private let cacheRoot: URL

  init(connection: ConnectionStore, session: URLSession = GallerySession.shared, cacheRoot: URL = CacheLocations.defaultRoot) {
    self.connection = connection
    self.session = session
    self.cacheRoot = cacheRoot
    rebuildContext()
  }

  var connectionError: GalleryError? {
    if case .failed(let error) = phase { error } else { nil }
  }

  var serverInfo: ServerInfo? {
    if case .connected(let info) = phase { info } else { nil }
  }

  /// Checks the paired Mac with /info. The project list loads at the same time, so a slow check never blocks it.
  func verify() async {
    guard let context else {
      phase = .unpaired
      return
    }
    let previous = phase
    phase = .verifying
    do {
      let info = try await context.client.info()
      guard self.context === context else { return }
      phase = .connected(info)
      connection.updateAppVersion(info.appVersion)
    } catch let error as GalleryError {
      guard self.context === context else { return }
      phase = .failed(error)
    } catch {
      guard self.context === context, phase == .verifying else { return }
      phase = previous
    }
  }

  /// Verifies the paired Mac unless it already has been, as it is just after `adopt`.
  func verifyIfNeeded() async {
    guard serverInfo == nil else { return }
    await verify()
  }

  /// Saves a pairing that has just been verified against its Mac and switches to it.
  func adopt(_ link: PairingLink, info: ServerInfo) throws(ConnectionStoreError) {
    try connection.pair(link)
    connection.updateAppVersion(info.appVersion)
    rebuildContext()
    phase = .connected(info)
    path = []
    pendingPairing = nil
    isShowingConnect = false
    isShowingServerSettings = false
  }

  /// Pairing links are never saved straight away: they carry a token, so the user confirms first.
  func handleOpenURL(_ url: URL) {
    do {
      let link = try PairingLink(url: url)
      isShowingConnect = false
      isShowingServerSettings = false
      pendingPairing = link
    } catch {
      linkError = error
    }
  }

  func disconnect() {
    connection.disconnect()
    context = nil
    phase = .unpaired
    path = []
    isShowingServerSettings = false
    isShowingConnect = false
  }

  /// The Mac no longer has this project, usually because it was renamed: back to the refreshed project list.
  func projectWentAway(named name: String) {
    path = []
    notice = "“\(name)” is no longer in Atelier. It may have been renamed or deleted."
    projectsReloadRequest += 1
  }

  func openPendingRoute(in projects: [ProjectSummary]) {
    guard let pendingRoute, let project = projects.first(where: { $0.id == pendingRoute.project }) else { return }
    self.pendingRoute = nil
    path = [.project(project)]
    if let image = pendingRoute.image {
      path.append(.viewer(project.id, start: image))
    }
  }

  private func rebuildContext() {
    guard let server = connection.server, let endpoint = try? connection.endpoint() else {
      context = nil
      phase = .unpaired
      return
    }
    context = GalleryContext(serverID: server.id, endpoint: endpoint, session: session, cacheRoot: cacheRoot)
    phase = .verifying
  }
}
