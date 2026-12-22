#if DEBUG
import Foundation

/// Debug launch arguments, read from the arguments domain of UserDefaults (`-AGDemo YES`, `-AGRoute connect`, ...).
nonisolated struct LaunchOptions: Sendable {
  enum InitialRoute: Hashable, Sendable {
    case projects
    case project(ProjectID)
    case viewer(ProjectID, ImageID)
    case connect

    init?(_ value: String) {
      if value == "projects" {
        self = .projects
      } else if value == "connect" {
        self = .connect
      } else if value.hasPrefix("project:") {
        self = .project(ProjectID(String(value.dropFirst("project:".count))))
      } else if value.hasPrefix("viewer:") {
        let parts = value.dropFirst("viewer:".count).split(separator: "/", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        self = .viewer(ProjectID(String(parts[0])), ImageID(String(parts[1])))
      } else {
        return nil
      }
    }
  }

  static let current = LaunchOptions(defaults: .standard)

  let isDemo: Bool
  let scenario: DemoScenario
  let latency: Duration
  let reset: Bool
  let route: InitialRoute?
  let columns: Int?
  /// How long the demo original upgrade takes, in seconds; unset uses the real upgrade against the demo server.
  let originalSeconds: Double?
  /// How long the demo server takes to render and send an original.
  let originalTime: Duration
  /// Makes the grid's rating and video badges accessibility elements, so UI tests can measure them.
  let exposesGridBadges: Bool
  /// Flips the player's mute as soon as a video plays, as its own mute button would; the simulator's button is inert.
  let togglesVideoMute: Bool

  init(defaults: UserDefaults) {
    isDemo = defaults.bool(forKey: "AGDemo")
    scenario = defaults.string(forKey: "AGDemoScenario").flatMap(DemoScenario.init(rawValue:)) ?? .normal
    let latencySeconds = defaults.object(forKey: "AGDemoLatency") == nil ? 0.15 : defaults.double(forKey: "AGDemoLatency")
    latency = .milliseconds(Int(max(latencySeconds, 0) * 1000))
    reset = defaults.bool(forKey: "AGReset")
    route = defaults.string(forKey: "AGRoute").flatMap(InitialRoute.init)
    let columns = defaults.integer(forKey: "AGColumns")
    self.columns = columns > 0 ? columns : nil
    let originalTimeSeconds =
      defaults.object(forKey: "AGDemoOriginalTime") == nil ? 2 : defaults.double(forKey: "AGDemoOriginalTime")
    originalTime = .milliseconds(Int(max(originalTimeSeconds, 0) * 1000))
    exposesGridBadges = defaults.bool(forKey: "AGGridBadgeElements")
    togglesVideoMute = defaults.bool(forKey: "AGDemoToggleMute")
    originalSeconds = defaults.object(forKey: "AGDemoOriginalSeconds") == nil ? nil : defaults.double(forKey: "AGDemoOriginalSeconds")
  }

  var demoOriginalUpgrader: (any OriginalUpgrader)? {
    guard let originalSeconds else { return nil }
    return DemoOriginalUpgrader(duration: .milliseconds(Int(max(originalSeconds, 0) * 1000)))
  }
}
#endif
