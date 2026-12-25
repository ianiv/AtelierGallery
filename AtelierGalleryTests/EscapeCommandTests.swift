import Foundation
import Testing

@testable import AtelierGallery

@MainActor
struct EscapeCommandTests {
  @Test func onlyTheCurrentOwnerReleasesTheClaim() {
    let first = UUID()
    let second = UUID()
    var ended: [String] = []
    EscapeCommand.claim("Done Selecting", owner: first) { ended.append("first") }
    EscapeCommand.claim("Done Selecting", owner: second) { ended.append("second") }
    EscapeCommand.release(owner: first)
    #expect(EscapeCommand.current?.owner == second)
    EscapeCommand.current?.action()
    #expect(ended == ["second"])

    EscapeCommand.release(owner: second)
    #expect(EscapeCommand.current == nil)
    EscapeCommand.claim("Done Selecting", owner: first) { ended.append("first") }
    EscapeCommand.release(owner: second)
    #expect(EscapeCommand.current?.owner == first)
    EscapeCommand.release(owner: first)
    #expect(EscapeCommand.current == nil)
  }

  @Test func releasingTheLatestClaimHandsEscapeBack() {
    let first = UUID()
    let second = UUID()
    var ended: [String] = []
    EscapeCommand.claim("Done Selecting", owner: first) { ended.append("first") }
    EscapeCommand.claim("Done Selecting", owner: second) { ended.append("second") }
    EscapeCommand.current?.action()
    EscapeCommand.release(owner: second)
    #expect(EscapeCommand.current?.owner == first)
    EscapeCommand.current?.action()
    #expect(ended == ["second", "first"])
    EscapeCommand.release(owner: first)
    #expect(EscapeCommand.current == nil)
  }
}
