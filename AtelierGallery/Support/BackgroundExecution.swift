import UIKit

/// Runs work under a background task assertion, so it can keep going for a while after the app leaves the
/// foreground. If the system runs out of background time the work is cancelled.
enum BackgroundExecution {
  /// Runs `operation`, holding the assertion until it returns or throws. Cancelling the caller cancels it too.
  static func run<Value: Sendable>(
    named name: String,
    operation: @escaping @Sendable () async throws -> Value
  ) async throws -> Value {
    try await run(named: name, assertion: BackgroundAssertion.init, operation: operation)
  }

  /// `run(named:operation:)` with the assertion made by `assertion`, given the name and what to do on expiry.
  static func run<Value: Sendable>(
    named name: String,
    assertion makeAssertion: (String, @escaping @MainActor () -> Void) -> BackgroundAssertion,
    operation: @escaping @Sendable () async throws -> Value
  ) async throws -> Value {
    let work = Task { try await operation() }
    let assertion = makeAssertion(name) { work.cancel() }
    defer { assertion.end() }
    return try await withTaskCancellationHandler {
      try await work.value
    } onCancel: {
      work.cancel()
    }
  }
}

/// One `beginBackgroundTask` that is ended exactly once: by `end()` or when the system expires it.
final class BackgroundAssertion {
  private var identifier = UIBackgroundTaskIdentifier.invalid
  private let onExpiration: @MainActor () -> Void

  init(name: String, onExpiration: @escaping @MainActor () -> Void) {
    self.onExpiration = onExpiration
    identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
      MainActor.assumeIsolated { self?.expire() }
    }
  }

  var isActive: Bool { identifier != .invalid }

  /// What the system's expiration handler does: tells the owner, then ends the assertion.
  func expire() {
    guard isActive else { return }
    onExpiration()
    end()
  }

  func end() {
    guard identifier != .invalid else { return }
    UIApplication.shared.endBackgroundTask(identifier)
    identifier = .invalid
  }
}
