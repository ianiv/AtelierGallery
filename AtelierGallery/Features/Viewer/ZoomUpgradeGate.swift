import CoreGraphics
import Foundation
import Observation

/// Decides when a zoomed image should be upgraded to the original: once the zoom has stayed at or past
/// `threshold` for `hold`, and only once per image unless the upgrade fails.
///
/// The view runs `waitForHold()` in `.task(id: gate.isArmed)`, so zooming back out cancels the wait.
@Observable
final class ZoomUpgradeGate {
  static let defaultThreshold: CGFloat = 1.5
  static let defaultHold: Duration = .milliseconds(500)

  private(set) var isArmed = false
  private(set) var hasFired = false
  @ObservationIgnored private(set) var scale: CGFloat = 1

  @ObservationIgnored let threshold: CGFloat
  @ObservationIgnored let hold: Duration
  @ObservationIgnored private let clock: any Clock<Duration>

  init(
    threshold: CGFloat = ZoomUpgradeGate.defaultThreshold,
    hold: Duration = ZoomUpgradeGate.defaultHold,
    clock: any Clock<Duration> = ContinuousClock()
  ) {
    self.threshold = threshold
    self.hold = hold
    self.clock = clock
  }

  /// Whether the image is zoomed at least as far as the threshold right now, whether or not the gate has fired.
  var isPastThreshold: Bool { scale >= threshold }

  func update(scale: CGFloat) {
    self.scale = scale
    let armed = !hasFired && scale >= threshold
    if armed != isArmed { isArmed = armed }
  }

  /// Returns true exactly once: when the zoom stayed past the threshold for the whole hold.
  func waitForHold() async -> Bool {
    guard isArmed else { return false }
    do {
      try await clock.sleep(for: hold)
    } catch {
      return false
    }
    guard isArmed, !hasFired else { return false }
    hasFired = true
    isArmed = false
    return true
  }

  /// Lets the next zoom gesture past the threshold try again, after an upgrade that failed.
  func reset() {
    hasFired = false
    isArmed = false
  }
}
