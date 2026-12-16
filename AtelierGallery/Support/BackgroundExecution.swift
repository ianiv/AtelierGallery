import UIKit

/// Runs work under a background task assertion, so it can keep going for a while after the app leaves the
/// foreground. If the system runs out of background time the work is cancelled.
enum BackgroundExecution {
  /// Runs `operation`, holding the assertion until it returns or throws. Cancelling the caller cancels it too.
  static func run<Value: Sendable>(
    named name: String,
    operation: @escaping @Sendable () async throws -> Value
  ) async throws -> Value {
    let work = Task { try await operation() }
    let assertion = BackgroundAssertion(name: name) { work.cancel() }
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

  init(name: String, onExpiration: @escaping @MainActor () -> Void) {
    identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
      MainActor.assumeIsolated {
        onExpiration()
        self?.end()
      }
    }
  }

  func end() {
    guard identifier != .invalid else { return }
    UIApplication.shared.endBackgroundTask(identifier)
    identifier = .invalid
  }
}
