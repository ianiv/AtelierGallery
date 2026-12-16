import CoreGraphics
import Testing

@testable import AtelierGallery

@MainActor
struct ZoomUpgradeGateTests {
  private let clock = ManualClock()

  @Test func firesAfterTheZoomIsHeld() async {
    let gate = ZoomUpgradeGate(clock: clock)
    gate.update(scale: 1.6)
    #expect(gate.isArmed)
    async let fired = gate.waitForHold()
    await clock.waitForSleepers()
    clock.advance(by: .milliseconds(499))
    #expect(clock.sleeperCount == 1)
    clock.advance(by: .milliseconds(1))
    #expect(await fired)
    #expect(gate.hasFired)
    #expect(!gate.isArmed)
  }

  @Test func doesNotArmBelowTheThreshold() async {
    let gate = ZoomUpgradeGate(clock: clock)
    gate.update(scale: 1.4)
    #expect(!gate.isArmed)
    #expect(await gate.waitForHold() == false)
  }

  @Test func zoomingOutDuringTheHoldDoesNotFire() async {
    let gate = ZoomUpgradeGate(clock: clock)
    gate.update(scale: 2)
    async let fired = gate.waitForHold()
    await clock.waitForSleepers()
    gate.update(scale: 1.2)
    clock.advance(by: .seconds(1))
    #expect(await fired == false)
    #expect(!gate.hasFired)
  }

  @Test func cancellingTheWaitDoesNotFire() async {
    let gate = ZoomUpgradeGate(clock: clock)
    gate.update(scale: 3)
    let wait = Task { await gate.waitForHold() }
    await clock.waitForSleepers()
    wait.cancel()
    #expect(await wait.value == false)
    #expect(!gate.hasFired)
  }

  @Test func firesOnlyOnceUntilReset() async {
    let gate = ZoomUpgradeGate(clock: clock)
    gate.update(scale: 2)
    async let first = gate.waitForHold()
    await clock.waitForSleepers()
    clock.advance(by: .seconds(1))
    #expect(await first)

    gate.update(scale: 1)
    gate.update(scale: 2.5)
    #expect(!gate.isArmed)

    gate.reset()
    gate.update(scale: 2.5)
    #expect(gate.isArmed)
  }
}

struct ViewerSizingTests {
  @Test func downsamplesToAboutThreeTimesTheScreen() {
    #expect(ViewerSizing.maxPixel(for: CGSize(width: 402, height: 874)) == 3072)
    #expect(ViewerSizing.maxPixel(for: CGSize(width: 874, height: 402)) == 3072)
    #expect(ViewerSizing.maxPixel(for: CGSize(width: 1032, height: 1376)) == 3072)
    #expect(ViewerSizing.maxPixel(for: CGSize(width: 300, height: 200)) == 1024)
  }
}

struct ManualClockTests {
  @Test func aSleepCancelledBeforeItStartsThrows() async {
    let clock = ManualClock()
    let sleep = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      try await clock.sleep(for: .seconds(1))
    }
    await #expect(throws: CancellationError.self) { try await sleep.value }
    #expect(clock.sleeperCount == 0)
  }
}
