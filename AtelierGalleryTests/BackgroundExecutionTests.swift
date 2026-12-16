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
    var expirations = 0
    let assertion = BackgroundAssertion(name: "Test") { expirations += 1 }
    #expect(assertion.isActive)
    assertion.end()
    #expect(!assertion.isActive)
    assertion.end()
    assertion.expire()
    #expect(!assertion.isActive)
    #expect(expirations == 0)
  }

  @Test func expiryCancelsTheOperationAndEndsTheAssertion() async throws {
    let gate = Gate()
    var assertion: BackgroundAssertion?
    let caller = Task {
      try await BackgroundExecution.run(
        named: "Test",
        assertion: { name, onExpiration in
          let made = BackgroundAssertion(name: name, onExpiration: onExpiration)
          assertion = made
          return made
        },
        operation: {
          await gate.wait()
          try Task.checkCancellation()
          return 1
        }
      )
    }
    while assertion == nil { await Task.yield() }
    let made = try #require(assertion)
    made.expire()
    #expect(!made.isActive)
    gate.open()
    let result = await caller.result
    #expect(throws: CancellationError.self) { try result.get() }
  }
}
