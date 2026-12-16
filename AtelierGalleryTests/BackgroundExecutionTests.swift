import Foundation
import Testing

@testable import AtelierGallery

@Suite(.timeLimit(.minutes(1)))
struct BackgroundExecutionTests {
  @Test func returnsTheOperationsResult() async throws {
    #expect(try await BackgroundExecution.run(named: "Test") { 42 } == 42)
  }

  @Test func cancellingTheCallerCancelsTheOperation() async throws {
    let gate = Gate()
    let caller = Task {
      try await BackgroundExecution.run(named: "Test") {
        await gate.wait()
        try Task.checkCancellation()
        return 1
      }
    }
    try await Task.sleep(for: .milliseconds(20))
    caller.cancel()
    gate.open()
    let result = await caller.result
    #expect(throws: CancellationError.self) { try result.get() }
  }

  @Test func anAssertionEndsOnce() {
    let assertion = BackgroundAssertion(name: "Test") {}
    assertion.end()
    assertion.end()
  }
}
