import Foundation

extension AppModel {
  static func launch() -> AppModel {
    let launched = Date.now
    Task { await ShareBatchFolder.sweep(madeBefore: launched) }
    #if DEBUG
    let options = LaunchOptions.current
    if let columns = options.columns { UserDefaults.standard.set(columns, forKey: GridLayout.columnsKey) }
    if options.isDemo { return demo(options) }
    let connection = ConnectionStore()
    if options.reset { connection.disconnect() }
    let model = AppModel(connection: connection)
    model.apply(options.route)
    return model
    #else
    return AppModel(connection: ConnectionStore())
    #endif
  }

  #if DEBUG
  static let demoDefaultsSuite = "ca.blogaholics.AtelierGallery.demo"

  /// Demo mode keeps its own defaults and an in-memory token, so it never touches a real pairing.
  private static func demo(_ options: LaunchOptions) -> AppModel {
    let defaults = UserDefaults(suiteName: demoDefaultsSuite) ?? .standard
    if options.reset { defaults.removePersistentDomain(forName: demoDefaultsSuite) }
    let connection = ConnectionStore(defaults: defaults, secrets: InMemorySecretStore())
    if options.route != .connect { _ = try? connection.pair(DemoFixtures.pairingLink) }
    let model = AppModel(connection: connection)
    model.apply(options.route)
    return model
  }

  private func apply(_ route: LaunchOptions.InitialRoute?) {
    switch route {
    case .connect:
      isShowingConnect = context != nil
    case .project(let project):
      pendingRoute = PendingRoute(project: project, image: nil)
    case .viewer(let project, let image):
      pendingRoute = PendingRoute(project: project, image: image)
    case .projects, nil:
      break
    }
  }
  #endif
}
