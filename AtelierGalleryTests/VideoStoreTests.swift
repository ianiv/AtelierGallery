import Foundation
import Synchronization
import Testing

@testable import AtelierGallery

@Suite(.timeLimit(.minutes(1)))
struct VideoStoreTests {
  private let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
  private let project = ProjectID("UG9ydHJhaXRz")
  private let image = ImageID("42")

  private func makeStore(_ server: FakeVideos, clock: ManualClock) -> VideoStore {
    VideoStore(cache: VideoCache(directory: directory), timing: VideoStore.Timing(clock: clock)) { key, folder, progress in
      try await server.fetch(key, into: folder, progress: progress)
    }
  }

  private func makeStore(_ server: FakeVideos, delays: DelayLog? = nil) -> VideoStore {
    let timing = VideoStore.Timing(
      sleep: { delay in delays?.append(delay) },
      stopwatch: { { .zero } }
    )
    return VideoStore(cache: VideoCache(directory: directory), timing: timing) { key, folder, progress in
      try await server.fetch(key, into: folder, progress: progress)
    }
  }

  private func download(in store: VideoStore) -> VideoDownload {
    store.downloads.download(for: image, in: project)
  }

  private func waitFor(_ state: VideoDownload.State, in store: VideoStore) async {
    while download(in: store).state != state { await Task.yield() }
  }

  @Test func pollsWhilePreparingThenDownloads() async throws {
    let clock = ManualClock()
    let server = FakeVideos(outcomes: [
      .preparing(nil, .seconds(1)), .preparing(0.5, .seconds(2)), .preparing(0.9, nil),
    ])
    let store = makeStore(server, clock: clock)
    let task = Task { try await store.file(for: image, in: project) }

    await clock.waitForSleepers()
    #expect(download(in: store).state == .preparing(progress: nil))
    clock.advance(by: .seconds(1))
    await server.wait { $0.started == 2 }
    await clock.waitForSleepers()
    #expect(download(in: store).state == .preparing(progress: 0.5))
    clock.advance(by: .seconds(1))
    #expect(clock.sleeperCount == 1, "Retry-After 2 should still be waiting")
    clock.advance(by: .seconds(1))
    await clock.waitForSleepers()
    #expect(download(in: store).state == .preparing(progress: 0.9))
    clock.advance(by: .seconds(1))

    let file = try await task.value
    #expect(server.stats.started == 4)
    #expect(try Data(contentsOf: file.url) == FakeVideos.body)
    #expect(file.url.path().hasPrefix(directory.appending(components: project.rawValue, image.rawValue, "").path()))
    #expect(download(in: store).state == .ready(file))
    #expect(download(in: store).fraction == 1)
  }

  @Test func retryAfterIsClampedToOneToFiveSeconds() async throws {
    let delays = DelayLog()
    let server = FakeVideos(outcomes: [
      .preparing(nil, .milliseconds(200)), .preparing(nil, .seconds(30)), .preparing(nil, nil), .preparing(0.5, .seconds(3)),
    ])
    _ = try await makeStore(server, delays: delays).file(for: image, in: project)
    #expect(delays.values == [.seconds(1), .seconds(5), .seconds(1), .seconds(3)])
  }

  @Test func stopsWaitingAfterTenMinutes() async throws {
    let clock = ManualClock()
    let server = FakeVideos(outcomes: Array(repeating: .preparing(0.1, .seconds(5)), count: 200))
    let store = makeStore(server, clock: clock)
    let task = Task { try await store.file(for: image, in: project) }
    var polls = 0
    while true {
      await waitForSleeperOrEnd(clock, task: task)
      guard clock.sleeperCount > 0 else { break }
      clock.advance(by: .seconds(5))
      polls += 1
    }
    let result = await task.result
    #expect(throws: GalleryError.preparationTimedOut) { try result.get() }
    #expect(polls == 120)
    #expect(download(in: store).state == .failed(.preparationTimedOut))
  }

  private func waitForSleeperOrEnd(_ clock: ManualClock, task: Task<OriginalFile, any Error>) async {
    let finished = Mutex(false)
    let watcher = Task {
      _ = await task.result
      finished.withLock { $0 = true }
    }
    defer { watcher.cancel() }
    while clock.sleeperCount == 0, !finished.withLock({ $0 }) { await Task.yield() }
  }

  @Test func failedEncodeFailsWithoutPollingAgain() async throws {
    let clock = ManualClock()
    let failure = GalleryError.server(status: 500, message: "The encode failed.")
    let server = FakeVideos(outcomes: [.preparing(0.2, .seconds(1)), .failure(failure)])
    let store = makeStore(server, clock: clock)
    let task = Task { try await store.file(for: image, in: project) }
    await clock.waitForSleepers()
    clock.advance(by: .seconds(1))
    let result = await task.result
    #expect(throws: failure) { try result.get() }
    #expect(server.stats.started == 2)
    #expect(download(in: store).state == .failed(failure))
  }

  @Test func cancellingWhilePreparingStopsPolling() async throws {
    let clock = ManualClock()
    let server = FakeVideos(outcomes: [.preparing(nil, .seconds(1))])
    let store = makeStore(server, clock: clock)
    let task = Task { try await store.file(for: image, in: project) }
    await clock.waitForSleepers()
    task.cancel()
    let result = await task.result
    #expect(throws: CancellationError.self) { try result.get() }
    while clock.sleeperCount > 0 { await Task.yield() }
    await waitFor(.idle, in: store)
    #expect(server.stats.started == 1)
    #expect(await store.waiterCount(for: image, in: project) == 0)
  }

  @Test func cancellingWhileDownloadingStopsTheDownload() async throws {
    let clock = ManualClock()
    let server = FakeVideos(open: false)
    let store = makeStore(server, clock: clock)
    let task = Task { try await store.file(for: image, in: project) }
    await waitFor(.downloading, in: store)
    #expect(download(in: store).fraction == 0.3)
    task.cancel()
    let result = await task.result
    #expect(throws: CancellationError.self) { try result.get() }
    await server.wait { $0.cancelled == 1 }
    await waitFor(.idle, in: store)
    #expect(store.cache.file(for: OriginalKey(project: project, image: image)) == nil)
  }

  @Test func aBusyMacIsPolledLikeAPreparingOne() async throws {
    let delays = DelayLog()
    let busy = FakeVideos.Outcome.failure(.busy(retryAfter: .seconds(30)))
    let server = FakeVideos(outcomes: Array(repeating: busy, count: 5) + [.preparing(nil, nil)])
    _ = try await makeStore(server, delays: delays).file(for: image, in: project)
    #expect(delays.values == Array(repeating: .seconds(5), count: 5) + [.seconds(1)], "Keeps polling while the Mac is busy")
    #expect(server.stats.started == 7)
  }

  @Test func busyCountsRestartAfterTheMacAnswers() async throws {
    let clock = ManualClock()
    let busy = FakeVideos.Outcome.failure(.busy(retryAfter: .seconds(1)))
    let server = FakeVideos(outcomes: [busy, busy, .preparing(0.2, nil), busy])
    let store = makeStore(server, clock: clock)
    let task = Task { try await store.file(for: image, in: project) }
    var attempts: [Int] = []
    for _ in 0..<4 {
      await clock.waitForSleepers()
      if case .waitingToRetry(let attempt, let delay) = download(in: store).state {
        attempts.append(attempt)
        #expect(delay == .seconds(1))
      }
      clock.advance(by: .seconds(1))
    }
    _ = try await task.value
    #expect(attempts == [1, 2, 1])
  }

  @Test func staysBusyUntilTheMacAnswers() async throws {
    let clock = ManualClock()
    let calls = Mutex(0)
    let gate = Gate()
    let store = VideoStore(cache: VideoCache(directory: directory), timing: VideoStore.Timing(clock: clock)) { _, _, _ in
      let call = calls.withLock { calls in
        calls += 1
        return calls
      }
      if call == 1 { throw GalleryError.busy(retryAfter: .seconds(2)) }
      await gate.wait()
      return .preparing(progress: 0.4, retryAfter: nil)
    }
    let task = Task { try await store.file(for: image, in: project) }
    await clock.waitForSleepers()
    #expect(download(in: store).state == .waitingToRetry(attempt: 1, delay: .seconds(2)))
    clock.advance(by: .seconds(2))
    while calls.withLock({ $0 }) < 2 { await Task.yield() }
    #expect(download(in: store).state == .waitingToRetry(attempt: 1, delay: .seconds(2)), "No preparing flash")
    gate.open()
    await waitFor(.preparing(progress: 0.4), in: store)
    task.cancel()
    _ = await task.result
  }

  @Test func aFileArrivingAfterABusyMacShowsItsDownload() async {
    let downloads = VideoDownloads()
    let key = OriginalKey(project: project, image: image)
    let flight = UUID()
    downloads.begin(key, flight: flight)
    downloads.waitToRetry(key, flight: flight, attempt: 1, delay: .seconds(1))
    downloads.progress(key, flight: flight, fraction: 0.25)
    let download = downloads.download(for: key)
    #expect(download.state == .downloading)
    #expect(download.fraction == 0.25)
    #expect(download.retryDate == nil)
  }

  @Test func aMacBusyForTenMinutesGivesUp() async throws {
    let clock = ManualClock()
    let busy = FakeVideos.Outcome.failure(.busy(retryAfter: .seconds(5)))
    let server = FakeVideos(outcomes: Array(repeating: busy, count: 200))
    let store = makeStore(server, clock: clock)
    let task = Task { try await store.file(for: image, in: project) }
    var polls = 0
    while true {
      await waitForSleeperOrEnd(clock, task: task)
      guard clock.sleeperCount > 0 else { break }
      if case .waitingToRetry = download(in: store).state {} else { Issue.record("Should show the Mac as busy") }
      clock.advance(by: .seconds(5))
      polls += 1
    }
    await #expect(throws: GalleryError.busy(retryAfter: .seconds(5))) { try await task.value }
    #expect(polls == 120)
  }

  @Test func concurrentRequestsShareOneDownload() async throws {
    let server = FakeVideos(open: false)
    let store = makeStore(server)
    async let first = store.file(for: image, in: project)
    async let second = store.file(for: image, in: project)
    while await store.waiterCount(for: image, in: project) != 2 { await Task.yield() }
    server.open()
    let files = try await [first, second]
    #expect(files[0] == files[1])
    #expect(server.stats.started == 1)
  }

  @Test func cachedVideoNeedsNoRequest() async throws {
    let server = FakeVideos()
    let downloaded = try await makeStore(server).file(for: image, in: project)
    let reopened = makeStore(server)
    #expect(await reopened.cachedFile(for: image, in: project) == downloaded)
    #expect(try await reopened.file(for: image, in: project) == downloaded)
    #expect(server.stats.started == 1)
    #expect(download(in: reopened).state == .ready(downloaded))
    #expect(await reopened.cachedFile(for: ImageID("7"), in: project) == nil)
  }

  @Test func refusesABodyThatIsNotAMovie() async throws {
    let server = FakeVideos(body: Data("<html>".utf8))
    await #expect(throws: GalleryError.invalidResponse("The Mac didn't send a video file.")) {
      _ = try await makeStore(server).file(for: image, in: project)
    }
  }

  @Test func trimLeavesVideosInUseAndDownloading() async throws {
    let store = makeStore(FakeVideos())
    let held = OriginalKey(project: project, image: image)
    let heldFile = try await store.file(for: image, in: project)
    let oldest = ImageID("1")
    let oldestFile = try await store.file(for: oldest, in: project)
    try FileManager.default.setAttributes(
      [.modificationDate: Date.distantPast], ofItemAtPath: heldFile.url.path(percentEncoded: false))
    let lease = store.leases.hold(held)
    #expect(store.leases.heldKeys == [held])

    await store.trimCache(toBytes: 0)
    #expect(FileManager.default.fileExists(atPath: heldFile.url.path(percentEncoded: false)), "Playing or shared")
    #expect(!FileManager.default.fileExists(atPath: oldestFile.url.path(percentEncoded: false)))

    lease.end()
    lease.end()
    #expect(store.leases.heldKeys.isEmpty)
    await store.trimCache(toBytes: 0)
    #expect(!FileManager.default.fileExists(atPath: heldFile.url.path(percentEncoded: false)))
  }

  @Test func trimLeavesAVideoStillDownloading() async throws {
    let server = FakeVideos(open: false)
    let store = makeStore(server)
    let task = Task { try await store.file(for: image, in: project) }
    while await store.waiterCount(for: image, in: project) != 1 { await Task.yield() }
    let key = OriginalKey(project: project, image: image)
    try FileManager.default.createDirectory(
      at: store.cache.storage.folder(for: key), withIntermediateDirectories: true)
    try FakeVideos.body.write(to: store.cache.storage.folder(for: key).appending(component: "old.mp4"))
    await store.trimCache(toBytes: 0)
    #expect(store.cache.hasFile(for: key), "A download in flight replaces the folder itself")
    server.open()
    _ = try await task.value
  }

  @Test func listsTheProjectsVideosOnThisDevice() async throws {
    let store = makeStore(FakeVideos())
    _ = try await store.file(for: image, in: project)
    _ = try await store.file(for: ImageID("a b"), in: project)
    #expect(await store.cache.cachedImages(in: project) == [image, ImageID("a b")])
    #expect(await store.cache.cachedImages(in: ProjectID("other")).isEmpty)
  }

  @Test func trimKeepsTheVideoBudgetApartFromOriginals() async throws {
    #expect(VideoCache.defaultLimit == 2 * 1024 * 1024 * 1024)
    let server = FakeVideos()
    let store = makeStore(server)
    let file = try await store.file(for: image, in: project)
    await store.cache.trim(toBytes: 0, now: .now)
    #expect(!FileManager.default.fileExists(atPath: file.url.path()))
  }
}

/// A scripted video endpoint: each fetch takes the next outcome, then serves the file once they run out.
nonisolated final class FakeVideos: Sendable {
  enum Outcome: Sendable {
    case preparing(Double?, Duration?)
    case failure(GalleryError)
  }

  struct Stats {
    var started = 0
    var cancelled = 0
  }

  static let body = Data([0, 0, 0, 0x18]) + Data("ftypmp42".utf8) + Data(repeating: 9, count: 32)

  private struct State {
    var stats = Stats()
    var outcomes: [Outcome]
    var isOpen: Bool
    var blocked: [UUID: CheckedContinuation<Void, Never>] = [:]
  }

  private let state: Mutex<State>
  private let body: Data

  init(open: Bool = true, outcomes: [Outcome] = [], body: Data = FakeVideos.body) {
    state = Mutex(State(outcomes: outcomes, isOpen: open))
    self.body = body
  }

  var stats: Stats { state.withLock { $0.stats } }

  func open() {
    let blocked = state.withLock { state in
      state.isOpen = true
      defer { state.blocked = [:] }
      return Array(state.blocked.values)
    }
    for continuation in blocked { continuation.resume() }
  }

  func wait(until predicate: @Sendable (Stats) -> Bool) async {
    while !predicate(stats) { await Task.yield() }
  }

  func fetch(_ key: OriginalKey, into folder: URL, progress: @Sendable (Double) -> Void) async throws -> VideoResponse {
    let outcome = state.withLock { state in
      state.stats.started += 1
      return state.outcomes.isEmpty ? nil : state.outcomes.removeFirst()
    }
    switch outcome {
    case .preparing(let fraction, let retryAfter): return .preparing(progress: fraction, retryAfter: retryAfter)
    case .failure(let error): throw error
    case nil: break
    }
    progress(0.3)
    await waitUntilOpen()
    if Task.isCancelled {
      state.withLock { $0.stats.cancelled += 1 }
      throw CancellationError()
    }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appending(component: "\(key.image.rawValue).mp4")
    try body.write(to: url)
    progress(1)
    return .file(OriginalFile(url: url, filename: url.lastPathComponent, isPoster: false), etag: "\"v1-\(key.image.rawValue)-hevc\"")
  }

  private func waitUntilOpen() async {
    let id = UUID()
    await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        let isFree = state.withLock { state in
          if state.isOpen || Task.isCancelled { return true }
          state.blocked[id] = continuation
          return false
        }
        if isFree { continuation.resume() }
      }
    } onCancel: {
      state.withLock { $0.blocked.removeValue(forKey: id) }?.resume()
    }
  }
}

nonisolated final class DelayLog: Sendable {
  private let storage = Mutex<[Duration]>([])

  func append(_ delay: Duration) { storage.withLock { $0.append(delay) } }
  var values: [Duration] { storage.withLock { $0 } }
}
