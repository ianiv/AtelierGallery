import Foundation
import Testing

@testable import AtelierGallery

struct RetryAfterTests {
  @Test func parsesDeltaSeconds() {
    #expect(RetryAfter.parse("5") == .seconds(5))
    #expect(RetryAfter.parse(" 0 ") == .zero)
  }

  @Test func parsesHTTPDate() {
    let now = Date(timeIntervalSince1970: 784_111_767)
    #expect(RetryAfter.parse("Sun, 06 Nov 1994 08:49:37 GMT", now: now) == .seconds(10))
  }

  @Test func pastDatesGiveZero() {
    let now = Date(timeIntervalSince1970: 784_111_800)
    #expect(RetryAfter.parse("Sun, 06 Nov 1994 08:49:37 GMT", now: now) == .zero)
  }

  @Test func rejectsGarbage() {
    #expect(RetryAfter.parse(nil) == nil)
    #expect(RetryAfter.parse("") == nil)
    #expect(RetryAfter.parse("soon") == nil)
    #expect(RetryAfter.parse("-3") == nil)
  }
}
