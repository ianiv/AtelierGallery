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

  init(outcomes: [(any Error)?] = [], holds: Bool = false) {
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
    return saved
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

  private func model(_ server: FakeRatingServer, project: FakeProject = FakeProject(count: 20)) async -> GridModel {
    let editor = RatingEditor(
      write: { image, rating in try await server.write(image, rating) },
      clock: clock,
      runInBackground: { _, operation in try await operation() }
    )
    let model = GridModel(
      project: ProjectID("TGlyYQ"),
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
    let server = FakeRatingServer(outcomes: [GalleryError.busy(retryAfter: .seconds(1))])
    let model = await model(server)
    model.ratings.set(4, for: first)
    await settle(server, writes: 1)
    await wait { model.ratings.failure != nil }
    #expect(rating(model, first) == 0)
    #expect(model.ratings.failure == .init(image: first, attempted: 4, error: .busy(retryAfter: .seconds(1))))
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
