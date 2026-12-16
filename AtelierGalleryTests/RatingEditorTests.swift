import Foundation
import Synchronization
import Testing

@testable import AtelierGallery

/// Records rating writes and answers each with the next queued outcome: nil for the image at the sent rating, or an
/// error to throw. Once the queue is empty every write succeeds. With `holds`, each write waits for `release()`.
nonisolated final class FakeRatingServer: Sendable {
  private struct State {
    var writes: [(image: ImageID, rating: Int)] = []
    var outcomes: [(any Error)?] = []
    var gates: [CheckedContinuation<Void, Never>] = []
    var holds = false
  }

  private let state = Mutex(State())

  /// What the Mac answers with, given the image at the sent rating.
  private let answer: @Sendable (GalleryImage) -> GalleryImage

  init(
    outcomes: [(any Error)?] = [],
    holds: Bool = false,
    answer: @escaping @Sendable (GalleryImage) -> GalleryImage = { $0 }
  ) {
    self.answer = answer
    state.withLock {
      $0.outcomes = outcomes
      $0.holds = holds
    }
  }

  var writes: [(image: ImageID, rating: Int)] { state.withLock { $0.writes } }
  var ratings: [Int] { writes.map(\.rating) }
  var waiting: Int { state.withLock { $0.gates.count } }

  func write(_ image: ImageID, _ rating: Int) async throws -> GalleryImage {
    let holds = state.withLock {
      $0.writes.append((image, rating))
      return $0.holds
    }
    if holds {
      await withCheckedContinuation { continuation in state.withLock { $0.gates.append(continuation) } }
    }
    let failure = state.withLock { $0.outcomes.isEmpty ? nil : $0.outcomes.removeFirst() }
    if let failure { throw failure }
    let index = 100_000 - (Int(image.rawValue) ?? 0)
    var saved = FakeProject.image(index)
    saved.rating = rating
    return answer(saved)
  }

  func release() {
    let gate = state.withLock { $0.gates.isEmpty ? nil : $0.gates.removeFirst() }
    gate?.resume()
  }

  func stopHolding() {
    state.withLock { $0.holds = false }
  }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct RatingEditorTests {
  private let clock = ManualClock()
  private let first = FakeProject.image(0).id
  private let second = FakeProject.image(1).id

  private func editor(_ server: FakeRatingServer) -> RatingEditor {
    RatingEditor(
      write: { image, rating in try await server.write(image, rating) },
      clock: clock,
      runInBackground: { _, operation in try await operation() }
    )
  }

  private func model(
    _ server: FakeRatingServer,
    project: FakeProject = FakeProject(count: 20),
    editor: RatingEditor? = nil
  ) async -> GridModel {
    let editor = editor ?? self.editor(server)
    let model = GridModel(
      project: ProjectID("UG9ydHJhaXRz"),
      loadPage: { cursor, limit in try await project.page(cursor: cursor, limit: limit) },
      ratings: editor
    )
    await model.loadFirstPage()
    return model
  }

  private func rating(_ model: GridModel, _ image: ImageID) -> Int? {
    model.image(withID: image)?.rating
  }

  private func wait(until condition: () -> Bool) async {
    while !condition() { await Task.yield() }
  }

  /// Lets the debounce run out, then waits for `writes` writes in all.
  private func settle(_ server: FakeRatingServer, writes: Int) async {
    await clock.waitForSleepers()
    clock.advance(by: RatingEditor.debounce)
    await wait { server.writes.count >= writes }
  }

  @Test func showsTheRatingAtOnceAndSavesItAfterTheDebounce() async {
    let server = FakeRatingServer()
    let model = await model(server)
    model.ratings.set(4, for: first)
    #expect(rating(model, first) == 4)
    #expect(model.ratings.pendingRating(for: first) == 4)
    #expect(server.writes.isEmpty)
    await settle(server, writes: 1)
    #expect(server.writes.first?.image == first)
    #expect(server.ratings == [4])
    await wait { model.ratings.pendingRating(for: first) == nil }
    #expect(rating(model, first) == 4)
    #expect(model.ratings.failure == nil)
  }

  @Test func quickChangesSendOnlyTheLast() async {
    let server = FakeRatingServer()
    let model = await model(server)
    model.ratings.set(2, for: first)
    model.ratings.set(3, for: first)
    model.ratings.set(5, for: first)
    await settle(server, writes: 1)
    await wait { model.ratings.pendingRating(for: first) == nil }
    #expect(server.ratings == [5])
    #expect(rating(model, first) == 5)
  }

  @Test func changingBackBeforeTheDebounceSendsNothing() async {
    let server = FakeRatingServer()
    let model = await model(server)
    model.ratings.set(3, for: first)
    model.ratings.set(0, for: first)
    await clock.waitForSleepers()
    clock.advance(by: RatingEditor.debounce)
    await wait { model.ratings.pendingRating(for: first) == nil }
    #expect(server.writes.isEmpty)
    #expect(rating(model, first) == 0)
  }

  @Test func eachImageIsSavedSeparately() async {
    let server = FakeRatingServer()
    let model = await model(server)
    model.ratings.set(1, for: first)
    model.ratings.set(2, for: second)
    await clock.waitForSleepers(2)
    clock.advance(by: RatingEditor.debounce)
    await wait { server.writes.count == 2 }
    #expect(Set(server.writes.map(\.image)) == [first, second])
  }

  @Test func aChangeDuringAWriteIsSentAfterIt() async {
    let server = FakeRatingServer(holds: true)
    let model = await model(server)
    model.ratings.set(3, for: first)
    await settle(server, writes: 1)
    await wait { server.waiting == 1 }
    model.ratings.set(5, for: first)
    await clock.waitForSleepers()
    clock.advance(by: RatingEditor.debounce)
    for _ in 0..<20 { await Task.yield() }
    #expect(server.ratings == [3], "Only one write per image is in flight")
    server.stopHolding()
    server.release()
    await wait { server.writes.count == 2 }
    await wait { model.ratings.pendingRating(for: first) == nil }
    #expect(server.ratings == [3, 5])
    #expect(rating(model, first) == 5)
  }

  @Test func anOlderAnswerDoesNotOverwriteANewerChange() async {
    let server = FakeRatingServer(holds: true)
    let model = await model(server)
    model.ratings.set(3, for: first)
    await settle(server, writes: 1)
    await wait { server.waiting == 1 }
    model.ratings.set(5, for: first)
    server.release()
    for _ in 0..<20 { await Task.yield() }
    #expect(rating(model, first) == 5)
    #expect(model.ratings.pendingRating(for: first) == 5)
    server.stopHolding()
    await clock.waitForSleepers()
    clock.advance(by: RatingEditor.debounce)
    await wait { model.ratings.pendingRating(for: first) == nil }
    #expect(server.ratings == [3, 5])
  }

  @Test func aRefusedRatingRollsBackAndCanBeRetried() async {
    let server = FakeRatingServer(outcomes: [GalleryError.forbidden])
    let model = await model(server)
    model.ratings.set(4, for: first)
    await settle(server, writes: 1)
    await wait { model.ratings.failure != nil }
    #expect(rating(model, first) == 0)
    #expect(model.ratings.failure == .init(image: first, attempted: 4, error: .forbidden))
    #expect(model.ratings.failureCount == 1)
    #expect(model.ratings.pendingRating(for: first) == nil)

    model.ratings.retry()
    #expect(rating(model, first) == 4)
    #expect(model.ratings.failure == nil)
    await settle(server, writes: 2)
    await wait { model.ratings.pendingRating(for: first) == nil }
    #expect(rating(model, first) == 4)
    #expect(model.ratings.failureCount == 1)
  }

  @Test func aBusyMacGetsTheRatingOnceMoreAfterItsRetryAfter() async {
    let server = FakeRatingServer(outcomes: [GalleryError.busy(retryAfter: .seconds(2))])
    let model = await model(server)
    model.ratings.set(4, for: first)
    await settle(server, writes: 1)
    await clock.waitForSleepers()
    clock.advance(by: .seconds(1))
    for _ in 0..<20 { await Task.yield() }
    #expect(server.writes.count == 1, "Waits for Retry-After")
    #expect(rating(model, first) == 4)
    #expect(model.ratings.failure == nil)
    clock.advance(by: .seconds(1))
    await wait { model.ratings.pendingRating(for: first) == nil }
    #expect(server.ratings == [4, 4])
    #expect(rating(model, first) == 4)
    #expect(model.ratings.failureCount == 0)
  }

  @Test func aMacStillBusyAfterTheResendShowsTheBanner() async {
    let busy = GalleryError.busy(retryAfter: .seconds(30))
    let server = FakeRatingServer(outcomes: [busy, busy])
    let model = await model(server)
    model.ratings.set(4, for: first)
    await settle(server, writes: 1)
    await clock.waitForSleepers()
    clock.advance(by: RatingEditor.longestBusyWait)
    await wait { model.ratings.failure != nil }
    #expect(server.writes.count == 2)
    #expect(model.ratings.failure == .init(image: first, attempted: 4, error: busy))
    #expect(rating(model, first) == 0)
  }

  @Test func aWriteCutOffInTheBackgroundIsSentAgainWhenTheAppIsBack() async {
    let server = FakeRatingServer(outcomes: [CancellationError()])
    let model = await model(server)
    model.ratings.set(4, for: first)
    model.ratings.isSceneActive = false
    await settle(server, writes: 1)
    await wait { server.writes.count == 1 }
    for _ in 0..<20 { await Task.yield() }
    #expect(rating(model, first) == 4, "The change is kept")
    #expect(model.ratings.pendingRating(for: first) == 4)
    #expect(model.ratings.failure == nil)
    #expect(server.writes.count == 1)

    model.ratings.isSceneActive = true
    await wait { model.ratings.pendingRating(for: first) == nil }
    #expect(server.ratings == [4, 4])
    #expect(rating(model, first) == 4)
    #expect(model.ratings.failureCount == 0)
  }

  @Test func aWriteCutOffTwiceRollsBackWithoutABanner() async {
    let server = FakeRatingServer(outcomes: [CancellationError(), CancellationError()])
    let model = await model(server)
    model.ratings.set(4, for: first)
    await settle(server, writes: 1)
    await wait { model.ratings.pendingRating(for: first) == nil }
    #expect(server.writes.count == 2)
    #expect(rating(model, first) == 0)
    #expect(model.ratings.failure == nil)
    #expect(model.ratings.failureCount == 0)
  }

  @Test func aConfirmedRatingTakesTheMacsCopyOfTheImage() async {
    let server = FakeRatingServer { saved in
      GalleryImage(
        id: saved.id, kind: saved.kind, width: saved.width, height: saved.height, createdAt: saved.createdAt,
        prompt: "Edited on the Mac", negativePrompt: saved.negativePrompt, model: saved.model, seed: saved.seed,
        rating: saved.rating, isVideo: saved.isVideo, video: saved.video, isDepthMap: saved.isDepthMap)
    }
    let model = await model(server)
    model.ratings.set(3, for: first)
    await settle(server, writes: 1)
    await wait { model.ratings.pendingRating(for: first) == nil }
    #expect(model.image(withID: first)?.prompt == "Edited on the Mac")
    #expect(rating(model, first) == 3)
  }

  @Test func aGridOpenedAgainSeesTheChangeStillOnItsWay() async {
    let server = FakeRatingServer(holds: true)
    let editor = editor(server)
    var left: GridModel? = await model(server, editor: editor)
    left?.ratings.set(4, for: first)
    await settle(server, writes: 1)
    left = nil

    let reopened = await model(server, editor: editor)
    #expect(rating(reopened, first) == 4, "The page from the Mac doesn't have the rating yet")
    server.stopHolding()
    server.release()
    await wait { editor.pendingRating(for: first) == nil }
    #expect(rating(reopened, first) == 4)
    #expect(!editor.hasUnsavedChanges)
  }

  @Test func aGridOpenedAgainRollsBackAChangeTheMacRefused() async {
    let server = FakeRatingServer(outcomes: [GalleryError.forbidden], holds: true)
    let editor = editor(server)
    var left: GridModel? = await model(server, editor: editor)
    left?.ratings.set(4, for: first)
    await settle(server, writes: 1)
    left = nil

    let reopened = await model(server, editor: editor)
    #expect(rating(reopened, first) == 4)
    server.stopHolding()
    server.release()
    await wait { editor.failure != nil }
    #expect(rating(reopened, first) == 0)
  }

  @Test func aRollbackReturnsToTheLastConfirmedRating() async {
    let server = FakeRatingServer(outcomes: [nil, GalleryError.unreachable(.timedOut)])
    let model = await model(server)
    model.ratings.set(2, for: first)
    await settle(server, writes: 1)
    await wait { model.ratings.pendingRating(for: first) == nil }
    model.ratings.set(4, for: first)
    await settle(server, writes: 2)
    await wait { model.ratings.failure != nil }
    #expect(rating(model, first) == 2)
    #expect(model.ratings.failure?.attempted == 4)
  }

  @Test func aRefreshKeepsAPendingRating() async {
    let server = FakeRatingServer(holds: true)
    let model = await model(server)
    model.ratings.set(4, for: first)
    await settle(server, writes: 1)
    await model.refresh()
    #expect(rating(model, first) == 4, "The page from the Mac doesn't have the rating yet")
    server.stopHolding()
    server.release()
    await wait { model.ratings.pendingRating(for: first) == nil }
    #expect(rating(model, first) == 4)
  }

  @Test func aProjectThatWentAwayLeavesTheGrid() async {
    let server = FakeRatingServer(outcomes: [GalleryError.notFound(code: "project_not_found")])
    let model = await model(server)
    model.ratings.set(4, for: first)
    await settle(server, writes: 1)
    await wait { model.isProjectGone }
    #expect(model.ratings.failure == nil)
  }

  @Test func ignoresImagesThatAreNotLoaded() async {
    let server = FakeRatingServer()
    let model = await model(server)
    model.ratings.set(4, for: ImageID("1"))
    #expect(model.ratings.pendingRating(for: ImageID("1")) == nil)
    #expect(clock.sleeperCount == 0)
  }

  @Test(arguments: [(0, 3, 3), (3, 3, 0), (3, 5, 5), (5, 1, 1), (1, 1, 0)])
  func tappingAStar(current: Int, tapped: Int, expected: Int) {
    #expect(RatingEditor.next(current: current, tapped: tapped) == expected)
  }
}

extension RatingEditorTests {
  @Test func aBusyMacWithoutRetryAfterGetsTheRatingAgainAfterASecond() async {
    let server = FakeRatingServer(outcomes: [GalleryError.busy(retryAfter: nil)])
    let model = await model(server)
    model.ratings.set(4, for: first)
    await settle(server, writes: 1)
    await clock.waitForSleepers()
    clock.advance(by: .milliseconds(999))
    for _ in 0..<20 { await Task.yield() }
    #expect(server.writes.count == 1, "Waits a second")
    clock.advance(by: .milliseconds(1))
    await wait { model.ratings.pendingRating(for: first) == nil }
    #expect(server.ratings == [4, 4])
    #expect(model.ratings.failure == nil)
  }

  @Test func aChangeMadeWhileABusyWriteWasOutIsStillResentOnce() async {
    let busy = GalleryError.busy(retryAfter: nil)
    let server = FakeRatingServer(outcomes: [busy, busy], holds: true)
    let model = await model(server)
    model.ratings.set(4, for: first)
    await settle(server, writes: 1)
    await wait { server.waiting == 1 }
    model.ratings.set(5, for: first)
    server.stopHolding()
    server.release()
    for _ in 0..<20 { await Task.yield() }
    #expect(model.ratings.pendingRating(for: first) == 5)
    await settle(server, writes: 2)
    #expect(server.ratings == [4, 5])
    await clock.waitForSleepers()
    clock.advance(by: RatingEditor.busyWaitWithoutRetryAfter)
    await wait { model.ratings.pendingRating(for: first) == nil }
    #expect(server.ratings == [4, 5, 5])
    #expect(rating(model, first) == 5)
    #expect(model.ratings.failure == nil)
  }

  @Test func aChangeMadeWhileACutOffWriteWasOutIsStillResumed() async {
    let server = FakeRatingServer(outcomes: [CancellationError(), CancellationError()], holds: true)
    let model = await model(server)
    model.ratings.set(4, for: first)
    await settle(server, writes: 1)
    await wait { server.waiting == 1 }
    model.ratings.set(5, for: first)
    server.stopHolding()
    server.release()
    for _ in 0..<20 { await Task.yield() }
    #expect(model.ratings.pendingRating(for: first) == 5)
    await settle(server, writes: 2)
    await wait { model.ratings.pendingRating(for: first) == nil }
    #expect(server.ratings == [4, 5, 5])
    #expect(rating(model, first) == 5)
  }

  @Test func retryOnlyHidesAFailureForAnImageTheGridNoLongerHas() async {
    let server = FakeRatingServer(outcomes: [GalleryError.forbidden])
    let editor = editor(server)
    let model = await model(server, editor: editor)
    model.ratings.set(4, for: first)
    await settle(server, writes: 1)
    await wait { editor.failure != nil }

    let emptied = await self.model(server, project: FakeProject(count: 0), editor: editor)
    #expect(emptied.ratings === editor)
    editor.retry()
    #expect(editor.failure == nil)
    #expect(!editor.hasUnsavedChanges)
    #expect(clock.sleeperCount == 0)
    #expect(server.writes.count == 1)
  }

  @Test func aFailureCanBeDismissed() async {
    let server = FakeRatingServer(outcomes: [GalleryError.forbidden])
    let model = await model(server)
    model.ratings.set(4, for: first)
    await settle(server, writes: 1)
    await wait { model.ratings.failure != nil }
    model.ratings.dismissFailure()
    #expect(model.ratings.failure == nil)
    #expect(rating(model, first) == 0)
  }
}
