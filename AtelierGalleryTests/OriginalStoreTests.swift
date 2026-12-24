import Foundation
import Synchronization
import Testing

@testable import AtelierGallery

@Suite(.timeLimit(.minutes(1)))
struct OriginalStoreTests {
  private let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
  private let project = ProjectID("UG9ydHJhaXRz")
  private let image = ImageID("42")

  private func makeStore(_ server: FakeOriginals, sleep: @escaping OriginalStore.Sleep = { _ in }) -> OriginalStore {
    OriginalStore(cache: OriginalCache(directory: directory), sleep: sleep) { key, folder, progress in
      try await server.download(key, into: folder, progress: progress)
    }
  }

  private func waitForWaiters(_ count: Int, on store: OriginalStore) async {
    while await store.waiterCount(for: image, in: project) != count { await Task.yield() }
  }

  private func download(in store: OriginalStore) -> OriginalDownload {
    store.downloads.download(for: image, in: project)
  }

  @Test func concurrentRequestsShareOneDownload() async throws {
    let server = FakeOriginals(open: false)
    let store = makeStore(server)
    async let first = store.file(for: image, in: project)
    async let second = store.file(for: image, in: project)
    await waitForWaiters(2, on: store)
    server.open()
    let files = try await [first, second]
    #expect(files[0] == files[1])
    #expect(server.stats.started == 1)
    #expect(try Data(contentsOf: files[0].url) == FakeOriginals.body)
  }

  @Test func cancellingOneOfTwoWaitersReturnsAtOnceAndKeepsTheDownload() async throws {
    let server = FakeOriginals(open: false)
    let store = makeStore(server)
    let cancelled = Task { try await store.file(for: image, in: project) }
    let kept = Task { try await store.file(for: image, in: project) }
    await waitForWaiters(2, on: store)
    cancelled.cancel()
    let result = await cancelled.result
    #expect(throws: CancellationError.self) { try result.get() }
    #expect(await store.waiterCount(for: image, in: project) == 1)
    server.open()
    _ = try await kept.value
    #expect(server.stats.started == 1)
    #expect(server.stats.cancelled == 0)
  }

  @Test func cancellingTheOnlyWaiterCancelsTheDownload() async throws {
    let server = FakeOriginals(open: false)
    let store = makeStore(server)
    let task = Task { try await store.file(for: image, in: project) }
    await server.wait { $0.inFlight == 1 }
    task.cancel()
    let result = await task.result
    #expect(throws: CancellationError.self) { try result.get() }
    await server.wait { $0.cancelled == 1 }
    #expect(await store.waiterCount(for: image, in: project) == 0)
    let download = download(in: store)
    while download.state != .idle { await Task.yield() }
  }

  @Test func cachedFileSkipsTheMac() async throws {
    let server = FakeOriginals()
    let downloaded = try await makeStore(server).file(for: image, in: project)
    let reopened = makeStore(server)
    #expect(await reopened.cachedFile(for: image, in: project) == downloaded)
    #expect(try await reopened.file(for: image, in: project) == downloaded)
    #expect(server.stats.started == 1)
    #expect(download(in: reopened).state == .ready(downloaded))
    #expect(await reopened.cachedFile(for: ImageID("7"), in: project) == nil)
  }

  @Test func keepsTheServersFilenameAndPosterFlag() async throws {
    let png = OriginalCache.pngSignature + Data(repeating: 0xCD, count: 2048)
    let stub = StubServer { _ in
      StubResponse(
        status: 200,
        headers: [
          "Content-Type": "image/png",
          "Content-Disposition": #"attachment; filename="Caf_ 3-42.png"; filename*=UTF-8''Caf%C3%A9%203-42.png"#,
          "X-Atelier-Poster": "1",
        ],
        body: png
      )
    }
    let store = OriginalStore(client: stub.client, directory: directory)
    let file = try await store.file(for: image, in: project)
    #expect(file.filename == "Café 3-42.png")
    #expect(file.isPoster)
    #expect(file.url == directory.appending(components: project.rawValue, image.rawValue, "Café 3-42.png"))
    #expect(try Data(contentsOf: file.url) == png)

    let reopened = OriginalStore(client: stub.client, directory: directory)
    let cached = try #require(await reopened.cachedFile(for: image, in: project))
    #expect(cached.filename == "Café 3-42.png")
    #expect(cached.isPoster)
  }

  @Test func publishesProgressThenTheFile() async throws {
    let server = FakeOriginals()
    let store = makeStore(server)
    let file = try await store.file(for: image, in: project)
    let download = download(in: store)
    #expect(download.state == .ready(file))
    #expect(download.fraction == 1)
  }

  @Test func busyRetriesAfterRetryAfterCappedAtTenSeconds() async throws {
    let server = FakeOriginals(outcomes: [.busy(.seconds(3)), .busy(nil), .busy(.seconds(30))])
    let delays = Mutex<[Duration]>([])
    let store = makeStore(server) { delay in delays.withLock { $0.append(delay) } }
    let file = try await store.file(for: image, in: project)
    #expect(file.filename == "42.png")
    #expect(delays.withLock { $0 } == [.seconds(3), OriginalStore.defaultRetryDelay, .seconds(10)])
    #expect(server.stats.started == 4)
  }

  @Test func busyGivesUpAfterThreeRetries() async throws {
    let server = FakeOriginals(outcomes: Array(repeating: .busy(.seconds(1)), count: 10))
    let delays = Mutex<[Duration]>([])
    let store = makeStore(server) { delay in delays.withLock { $0.append(delay) } }
    await #expect(throws: GalleryError.busy(retryAfter: .seconds(1))) {
      _ = try await store.file(for: image, in: project)
    }
    #expect(server.stats.started == OriginalStore.maxRetries + 1)
    #expect(delays.withLock { $0.count } == OriginalStore.maxRetries)
    #expect(download(in: store).state == .failed(.busy(retryAfter: .seconds(1))))
  }

  @Test func waitingToRetryIsCancellable() async throws {
    let clock = ManualClock()
    let server = FakeOriginals(outcomes: [.busy(.seconds(5))])
    let store = makeStore(server) { try await clock.sleep(for: $0) }
    let task = Task { try await store.file(for: image, in: project) }
    await clock.waitForSleepers()
    #expect(download(in: store).state == .waitingToRetry(attempt: 1, delay: .seconds(5)))
    let retryIn = try #require(download(in: store).retryDate).timeIntervalSinceNow
    #expect(retryIn > 4 && retryIn <= 5)
    task.cancel()
    let result = await task.result
    #expect(throws: CancellationError.self) { try result.get() }
    while clock.sleeperCount > 0 { await Task.yield() }
    #expect(server.stats.started == 1)
  }

  @Test func notFoundFailsWithoutRetrying() async throws {
    let server = FakeOriginals(outcomes: [.failure(.notFound(code: "image_not_found"))])
    let store = makeStore(server)
    await #expect(throws: GalleryError.notFound(code: "image_not_found")) {
      _ = try await store.file(for: image, in: project)
    }
    #expect(server.stats.started == 1)
    #expect(download(in: store).error == .notFound(code: "image_not_found"))
  }

  @Test func trimRemovesLeastRecentlyUsedOriginals() async throws {
    let cache = OriginalCache(directory: directory)
    let manager = FileManager.default
    var folders: [URL] = []
    for index in 0..<3 {
      let key = OriginalKey(project: project, image: ImageID("\(index)"))
      let staging = cache.makeStagingFolder()
      try manager.createDirectory(at: staging, withIntermediateDirectories: true)
      try (OriginalCache.pngSignature + Data(repeating: 1, count: 10_000)).write(to: staging.appending(component: "\(index).png"))
      let file = try cache.install(OriginalFile(url: staging, filename: "\(index).png", isPoster: false), stagedIn: staging, for: key)
      let date = Date(timeIntervalSinceNow: Double(index - 10) * 60)
      try manager.setAttributes([.modificationDate: date], ofItemAtPath: file.url.path())
      folders.append(cache.folder(for: key))
    }
    let abandoned = cache.makeStagingFolder()
    try manager.createDirectory(at: abandoned, withIntermediateDirectories: true)

    await cache.trim(toBytes: 25_000, now: Date(timeIntervalSinceNow: 2 * 60 * 60))
    #expect(!manager.fileExists(atPath: folders[0].path()))
    #expect(manager.fileExists(atPath: folders[1].path()))
    #expect(manager.fileExists(atPath: folders[2].path()))
    #expect(!manager.fileExists(atPath: abandoned.path()))
  }

  @Test func trimCacheKeepsLeasedOriginals() async throws {
    let store = makeStore(FakeOriginals())
    let leased = try await store.file(for: image, in: project)
    let other = try await store.file(for: ImageID("7"), in: project)
    let lease = store.leases.hold(OriginalKey(project: project, image: image))
    await store.trimCache(toBytes: 0)
    #expect(FileManager.default.fileExists(atPath: leased.url.path()))
    #expect(!FileManager.default.fileExists(atPath: other.url.path()))
    lease.end()
    await store.trimCache(toBytes: 0)
    #expect(!FileManager.default.fileExists(atPath: leased.url.path()))
  }

  @Test func trimCacheKeepsAnOriginalBeingDownloadedAgain() async throws {
    let server = FakeOriginals()
    let store = makeStore(server)
    let cached = try await store.file(for: image, in: project)
    server.close()
    try FileManager.default.removeItem(at: cached.url)
    let again = Task { try await store.file(for: image, in: project) }
    await waitForWaiters(1, on: store)
    try FakeOriginals.body.write(to: cached.url)
    await store.trimCache(toBytes: 0)
    #expect(FileManager.default.fileExists(atPath: cached.url.path()))
    server.open()
    _ = try await again.value
  }

  @Test func trimKeepsAStagingFolderThatIsStillInUse() async throws {
    let cache = OriginalCache(directory: directory)
    let staging = cache.makeStagingFolder()
    try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
    await cache.trim(toBytes: 0, now: Date(timeIntervalSinceNow: 59 * 60))
    #expect(FileManager.default.fileExists(atPath: staging.path()))
  }

  @Test(arguments: [Data(), Data("not a png".utf8), OriginalCache.pngSignature.prefix(4)])
  func installRefusesAFileThatIsNotAPNG(_ body: Data) throws {
    let cache = OriginalCache(directory: directory)
    let key = OriginalKey(project: project, image: image)
    let staging = cache.makeStagingFolder()
    try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
    let url = staging.appending(component: "42.png")
    try body.write(to: url)
    #expect(throws: GalleryError.self) {
      _ = try cache.install(OriginalFile(url: url, filename: "42.png", isPoster: false), stagedIn: staging, for: key)
    }
    #expect(cache.file(for: key) == nil)
  }

  @Test func aFailedInstallLeavesNoCacheEntry() async throws {
    let server = FakeOriginals { try Data().write(to: $0) }
    let store = makeStore(server)
    await #expect(throws: GalleryError.self) {
      _ = try await store.file(for: image, in: project)
    }
    let cache = OriginalCache(directory: directory)
    #expect(cache.file(for: OriginalKey(project: project, image: image)) == nil)
    #expect(await store.cachedFile(for: image, in: project) == nil)
    let staged = try FileManager.default.contentsOfDirectory(atPath: directory.appending(component: ".staging").path())
    #expect(staged.isEmpty)
    #expect(download(in: store).error != nil)
  }

  @Test func aCancelledDownloadThatStartsLateLeavesTheNewerOneAlone() async throws {
    let downloads = OriginalDownloads()
    let key = OriginalKey(project: project, image: image)
    let newer = UUID()
    downloads.begin(key, flight: newer)
    let stale = Task { downloads.begin(key, flight: UUID()) }
    stale.cancel()
    await stale.value
    downloads.progress(key, flight: newer, fraction: 0.5)
    #expect(downloads.download(for: key).fraction == 0.5)
    let file = OriginalFile(url: directory.appending(component: "42.png"), filename: "42.png", isPoster: false)
    downloads.finish(key, flight: newer, with: .success(file))
    #expect(downloads.download(for: key).state == .ready(file))
  }

  @Test func idsThatLookLikePathsStayInsideTheCache() {
    let cache = OriginalCache(directory: directory)
    let folder = cache.folder(for: OriginalKey(project: ProjectID(".."), image: ImageID("../x")))
    #expect(folder.standardizedFileURL.path().hasPrefix(directory.standardizedFileURL.path()))
  }
}

/// Serves original downloads for `OriginalStore`. While closed, each download blocks until `open()` or until it is
/// cancelled. Each download takes the next scripted outcome, then succeeds once they run out.
nonisolated final class FakeOriginals: Sendable {
  enum Outcome: Sendable {
    case busy(Duration?)
    case failure(GalleryError)
  }

  struct Stats {
    var started = 0
    var inFlight = 0
    var cancelled = 0
  }

  static let body = OriginalCache.pngSignature + Data("png".utf8)

  private struct State {
    var stats = Stats()
    var outcomes: [Outcome]
    var isOpen: Bool
    var blocked: [UUID: CheckedContinuation<Void, Never>] = [:]
  }

  private let state: Mutex<State>
  private let writeFile: @Sendable (URL) throws -> Void

  init(
    open: Bool = true,
    outcomes: [Outcome] = [],
    writeFile: @escaping @Sendable (URL) throws -> Void = { try FakeOriginals.body.write(to: $0) }
  ) {
    state = Mutex(State(outcomes: outcomes, isOpen: open))
    self.writeFile = writeFile
  }

  var stats: Stats { state.withLock { $0.stats } }

  func close() {
    state.withLock { $0.isOpen = false }
  }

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

  func download(_ key: OriginalKey, into folder: URL, progress: @Sendable (Double) -> Void) async throws -> OriginalFile {
    let outcome = state.withLock { state in
      state.stats.started += 1
      state.stats.inFlight += 1
      return state.outcomes.isEmpty ? nil : state.outcomes.removeFirst()
    }
    defer { state.withLock { $0.stats.inFlight -= 1 } }
    await waitUntilOpen()
    if Task.isCancelled {
      state.withLock { $0.stats.cancelled += 1 }
      throw CancellationError()
    }
    switch outcome {
    case .busy(let retryAfter): throw GalleryError.busy(retryAfter: retryAfter)
    case .failure(let error): throw error
    case nil: break
    }
    progress(0.5)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appending(component: "\(key.image.rawValue).png")
    try writeFile(url)
    progress(1)
    return OriginalFile(url: url, filename: url.lastPathComponent, isPoster: false)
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
