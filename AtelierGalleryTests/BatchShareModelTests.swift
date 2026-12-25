import Foundation
import Synchronization
import Testing
import UIKit

@testable import AtelierGallery

/// Runs the batch like `BackgroundExecution`, but lets a test expire it as the system would.
final class FakeBatchRunner {
  private(set) var runs = 0
  private var current: Task<Void, Never>?

  var run: BatchShareModel.BackgroundRunner {
    { [self] _, operation in
      runs += 1
      let work = Task { await operation() }
      current = work
      await withTaskCancellationHandler {
        await work.value
      } onCancel: {
        work.cancel()
      }
    }
  }

  func expire() {
    current?.cancel()
  }
}

/// Serves originals per image: each image takes its own scripted failures, then succeeds. A held image blocks until
/// it is released or its download is cancelled.
nonisolated final class BatchOriginals: Sendable {
  private struct State {
    var started: [ImageID: Int] = [:]
    var inFlight = 0
    var maxInFlight = 0
    var cancelled = 0
    var failures: [ImageID: [GalleryError]]
    var held: Set<ImageID>
    var blocked: [UUID: (ImageID, CheckedContinuation<Void, Never>)] = [:]
  }

  private let state: Mutex<State>
  private let filename: @Sendable (ImageID) -> String

  init(
    failures: [ImageID: [GalleryError]] = [:],
    holding held: Set<ImageID> = [],
    filename: @escaping @Sendable (ImageID) -> String = { "\($0.rawValue).png" }
  ) {
    state = Mutex(State(failures: failures, held: held))
    self.filename = filename
  }

  func started(_ id: ImageID) -> Int { state.withLock { $0.started[id] ?? 0 } }
  var totalStarted: Int { state.withLock { $0.started.values.reduce(0, +) } }
  var inFlight: Int { state.withLock { $0.inFlight } }
  var maxInFlight: Int { state.withLock { $0.maxInFlight } }
  var cancelled: Int { state.withLock { $0.cancelled } }

  func hold(_ id: ImageID) {
    state.withLock { _ = $0.held.insert(id) }
  }

  func release(_ id: ImageID) {
    let blocked = state.withLock { state in
      state.held.remove(id)
      let matching = state.blocked.filter { $0.value.0 == id }
      for key in matching.keys { state.blocked[key] = nil }
      return matching.values.map(\.1)
    }
    for continuation in blocked { continuation.resume() }
  }

  func releaseAll() {
    let blocked = state.withLock { state in
      state.held = []
      defer { state.blocked = [:] }
      return state.blocked.values.map(\.1)
    }
    for continuation in blocked { continuation.resume() }
  }

  func wait(until predicate: @Sendable (BatchOriginals) -> Bool) async {
    while !predicate(self) { await Task.yield() }
  }

  func download(_ key: OriginalKey, into folder: URL) async throws -> OriginalFile {
    let failure = state.withLock { state in
      state.started[key.image, default: 0] += 1
      state.inFlight += 1
      state.maxInFlight = max(state.maxInFlight, state.inFlight)
      return state.failures[key.image]?.isEmpty == false ? state.failures[key.image]?.removeFirst() : nil
    }
    defer { state.withLock { $0.inFlight -= 1 } }
    await waitUntilReleased(key.image)
    if Task.isCancelled {
      state.withLock { $0.cancelled += 1 }
      throw CancellationError()
    }
    if let failure { throw failure }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appending(component: filename(key.image))
    try FakeOriginals.body.write(to: url)
    return OriginalFile(url: url, filename: url.lastPathComponent, isPoster: false)
  }

  private func waitUntilReleased(_ image: ImageID) async {
    let id = UUID()
    await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        let isFree = state.withLock { state in
          if !state.held.contains(image) || Task.isCancelled { return true }
          state.blocked[id] = (image, continuation)
          return false
        }
        if isFree { continuation.resume() }
      }
    } onCancel: {
      state.withLock { $0.blocked.removeValue(forKey: id) }?.1.resume()
    }
  }
}

@Suite(.timeLimit(.minutes(1)))
struct BatchShareModelTests {
  private let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
  private let project = ProjectID("UG9ydHJhaXRz")
  private let images = (0..<5).map { FakeProject.image($0) }

  private var folderRoot: URL { directory.appending(component: "Share") }

  private func makeStore(_ server: BatchOriginals, sleep: @escaping OriginalStore.Sleep = { _ in }) -> OriginalStore {
    OriginalStore(cache: OriginalCache(directory: directory.appending(component: "o")), sleep: sleep) { key, folder, _ in
      try await server.download(key, into: folder)
    }
  }

  private func makeModel(
    _ store: OriginalStore,
    videos: VideoStore? = nil,
    presenter: FakeSharePresenter = FakeSharePresenter(),
    runner: FakeBatchRunner = FakeBatchRunner(),
    freeSpace: Int64? = nil,
    strip: ShareModel.Strip? = nil
  ) -> BatchShareModel {
    BatchShareModel(
      store: store,
      videos: videos,
      presenter: presenter,
      folderRoot: folderRoot,
      runInBackground: runner.run,
      freeSpace: { freeSpace },
      strip: strip ?? { file, _ in file },
      stripVideo: { file, _ in file }
    )
  }

  private func requests(_ count: Int, removingMetadata: Bool = false) -> [ShareModel.Request] {
    images.prefix(count).map { ShareModel.Request(image: $0, project: project, removesMetadata: removingMetadata, sharesVideo: false) }
  }

  private func key(_ index: Int) -> OriginalKey { OriginalKey(project: project, image: images[index].id) }

  private func wait(until condition: () -> Bool) async {
    while !condition() { await Task.yield() }
  }

  private func handOffItems(_ model: BatchShareModel) -> [ShareItem]? {
    if case .handingOff(let items) = model.phase { items } else { nil }
  }

  private func failure(_ model: BatchShareModel) -> BatchShareModel.Failure? {
    if case .failed(let failure) = model.phase { failure } else { nil }
  }

  private func batchFolders() -> [URL] {
    (try? FileManager.default.contentsOfDirectory(at: folderRoot, includingPropertiesForKeys: nil)) ?? []
  }

  @Test func aCachedBatchPresentsWithoutTheModal() async throws {
    let server = BatchOriginals()
    let store = makeStore(server)
    for image in images { _ = try await store.file(for: image.id, in: project) }
    let presenter = FakeSharePresenter()
    let model = makeModel(store, presenter: presenter)
    var phases: [BatchShareModel.Phase] = []
    model.start(requests(5, removingMetadata: true))
    while presenter.batches.isEmpty {
      phases.append(model.phase)
      await Task.yield()
    }
    #expect(!phases.contains(.working))
    let batch = try #require(presenter.batches.first)
    #expect(batch.title == "5 Images")
    #expect(batch.items.map(\.file.filename) == images.map { "\($0.id.rawValue).png" })
    let folder = try #require(batchFolders().first)
    for item in batch.items {
      #expect(item.file.url.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL)
      #expect(FileManager.default.fileExists(atPath: item.file.url.path()))
    }
    #expect(server.totalStarted == 5)
  }

  @Test func fetchesAtMostTwoOriginalsAtOnce() async throws {
    let server = BatchOriginals(holding: Set(images.map(\.id)))
    let model = makeModel(makeStore(server))
    model.start(requests(5))
    await server.wait { $0.inFlight == 2 }
    for _ in 0..<100 { await Task.yield() }
    #expect(server.totalStarted == 2)
    #expect(model.phase == .working)
    server.releaseAll()
    await wait { handOffItems(model) != nil }
    #expect(server.maxInFlight == 2)
    #expect(server.totalStarted == 5)
    #expect(handOffItems(model)?.count == 5)
  }

  @Test func asksForEveryVideoAtOnce() async throws {
    let originals = BatchOriginals(holding: Set(images.map(\.id)))
    let store = makeStore(originals)
    let server = FakeVideos(open: false)
    let timing = VideoStore.Timing(sleep: { _ in await Task.yield() }, stopwatch: { { .zero } })
    let videos = VideoStore(cache: VideoCache(directory: directory.appending(component: "v")), timing: timing) { key, folder, progress in
      try await server.fetch(key, into: folder, progress: progress)
    }
    let model = makeModel(store, videos: videos)
    let clips = (10..<13).map { FakeProject.image($0, isVideo: true) }
    let mixed =
      clips.map { ShareModel.Request(image: $0, project: project, removesMetadata: false, sharesVideo: true) } + requests(2)
    model.start(mixed)
    await server.wait { $0.started == 3 }
    await originals.wait { $0.inFlight == 2 }
    #expect(model.noun == "5 Items")
    server.open()
    originals.releaseAll()
    await wait { handOffItems(model) != nil }
    #expect(handOffItems(model)?.map(\.file.filename).prefix(3) == ["99990.mp4", "99989.mp4", "99988.mp4"])
  }

  @Test func countsFinishedItemsAndTheirBytes() async throws {
    let server = BatchOriginals(holding: [images[2].id])
    let model = makeModel(makeStore(server))
    model.start(requests(3))
    await wait { model.doneCount == 2 }
    #expect(model.doneBytes == Int64(FakeOriginals.body.count * 2))
    #expect(BatchShareProgressView.count(done: 2, of: 3, bytes: 0) == "2 of 3")
    await wait { model.activity(at: .now) == "Mac is preparing the original…" }
    #expect(model.fraction >= 2.0 / 3)
    server.releaseAll()
    await wait { handOffItems(model) != nil }
  }

  @Test func aBusyItemGoesToTheBackOnceThenFails() async throws {
    let busy = Array(repeating: GalleryError.busy(retryAfter: nil), count: 2 * (OriginalStore.maxRetries + 1))
    let server = BatchOriginals(failures: [images[0].id: busy])
    let presenter = FakeSharePresenter()
    let model = makeModel(makeStore(server), presenter: presenter)
    model.start(requests(3))
    await wait { failure(model) != nil }
    let failure = try #require(failure(model))
    #expect(failure.error == .busy(retryAfter: nil))
    #expect(failure.missing == 1)
    #expect(failure.total == 3)
    #expect(!failure.stopsBatch)
    #expect(server.started(images[0].id) == 2 * (OriginalStore.maxRetries + 1))
    #expect(server.started(images[1].id) == 1)
    #expect(presenter.batches.isEmpty)
  }

  @Test func aFailedItemSharesNothingAndTryAgainFetchesOnlyIt() async throws {
    let server = BatchOriginals(failures: [images[1].id: [.notFound(code: "image_not_found")]])
    let presenter = FakeSharePresenter()
    let model = makeModel(makeStore(server), presenter: presenter)
    model.start(requests(3))
    await wait { failure(model) != nil }
    let failure = try #require(failure(model))
    #expect(failure == .init(error: .notFound(code: "image_not_found"), missing: 1, total: 3, stopsBatch: false))
    #expect(BatchShareProgressView.text(for: failure).title == "Couldn't Get 1 of 3")
    #expect(model.isShowingModal)
    #expect(presenter.batches.isEmpty)

    model.retry()
    await wait { handOffItems(model) != nil }
    #expect(server.started(images[0].id) == 1)
    #expect(server.started(images[1].id) == 2)
    #expect(server.started(images[2].id) == 1)
    model.modalDidDismiss()
    #expect(presenter.batches.first?.items.count == 3)
  }

  @Test func aRefusedTokenStopsTheBatchAtOnce() async throws {
    let server = BatchOriginals(failures: [images[0].id: [.unauthorized]], holding: [images[1].id])
    server.hold(images[0].id)
    let model = makeModel(makeStore(server))
    model.start(requests(4))
    await server.wait { $0.inFlight == 2 }
    server.release(images[0].id)
    await wait { failure(model) != nil }
    let failure = try #require(failure(model))
    #expect(failure.stopsBatch)
    #expect(failure.error == .unauthorized)
    #expect(failure.missing == 4)
    await server.wait { $0.cancelled == 1 }
    #expect(server.totalStarted == 2)
  }

  @Test func cancellingLeavesNothingBehind() async throws {
    let server = BatchOriginals(holding: Set(images.map(\.id)))
    let store = makeStore(server)
    let zoom = Task { try await store.file(for: images[0].id, in: project) }
    while await store.waiterCount(for: images[0].id, in: project) != 1 { await Task.yield() }
    let model = makeModel(store)
    model.start(requests(3))
    while await store.waiterCount(for: images[0].id, in: project) != 2 { await Task.yield() }
    await server.wait { $0.inFlight == 2 }
    #expect(store.leases.heldKeys.count == 3)
    model.cancel()
    #expect(model.phase == .idle)
    #expect(store.leases.heldKeys.isEmpty)
    while await store.waiterCount(for: images[1].id, in: project) != 0 { await Task.yield() }
    #expect(await store.waiterCount(for: images[0].id, in: project) == 1)
    #expect(batchFolders().isEmpty)
    server.releaseAll()
    _ = try await zoom.value
  }

  @Test func removingMetadataSharesTheStrippedCopies() async throws {
    let stripped = StripLog()
    let model = makeModel(makeStore(BatchOriginals())) { file, _ in
      stripped.record(file.filename)
      return file
    }
    model.start(requests(2, removingMetadata: true))
    await wait { handOffItems(model) != nil }
    #expect(stripped.names.sorted() == ["99999.png", "100000.png"].sorted())
  }

  @Test func keepingMetadataSharesTheOriginals() async throws {
    let stripped = StripLog()
    let model = makeModel(makeStore(BatchOriginals())) { file, _ in
      stripped.record(file.filename)
      return file
    }
    model.start(requests(2))
    await wait { handOffItems(model) != nil }
    #expect(stripped.names.isEmpty)
  }

  @Test func aStrippingFailureFailsOnlyThatItem() async throws {
    let broken = images[1].id
    let model = makeModel(makeStore(BatchOriginals())) { file, key in
      if key.image == broken { throw GalleryError.invalidResponse("Unknown critical chunk") }
      return file
    }
    model.start(requests(3, removingMetadata: true))
    await wait { failure(model) != nil }
    #expect(failure(model)?.missing == 1)
    #expect(failure(model)?.stopsBatch == false)
    #expect(model.states[0].file != nil)
    #expect(model.states[2].file != nil)
  }

  @Test func clonesGetUniqueNames() async throws {
    let server = BatchOriginals(filename: { _ in "Portraits.png" })
    let model = makeModel(makeStore(server))
    model.start(requests(3))
    await wait { handOffItems(model) != nil }
    #expect(handOffItems(model)?.map(\.file.filename) == ["Portraits.png", "Portraits 2.png", "Portraits 3.png"])
  }

  @Test func notEnoughSpaceFailsBeforeFetching() async throws {
    let server = BatchOriginals()
    let model = makeModel(makeStore(server), freeSpace: 100_000_000)
    model.start(requests(2))
    let failure = try #require(failure(model))
    #expect(failure.stopsBatch)
    if case .storageFailure = failure.error {} else { Issue.record("Expected a storage failure") }
    #expect(server.totalStarted == 0)
  }

  @Test func reportsWhetherTheShareWasCompleted() async throws {
    let presenter = FakeSharePresenter()
    let model = makeModel(makeStore(BatchOriginals()), presenter: presenter)
    var completions = 0
    model.start(requests(2)) { completions += 1 }
    await wait { handOffItems(model) != nil }
    model.modalDidDismiss()
    #expect(batchFolders().count == 1)
    presenter.finishBatch(completed: false)
    #expect(model.phase == .idle)
    #expect(completions == 0)
    #expect(batchFolders().isEmpty)

    model.start(requests(2)) { completions += 1 }
    await wait { presenter.batches.count == 2 }
    presenter.finishBatch(completed: true)
    #expect(completions == 1)
    #expect(model.isIdle)
  }

  @Test func namesWhatIsShared() {
    #expect(BatchShareModel.noun(images: 1, videos: 0) == "1 Image")
    #expect(BatchShareModel.noun(images: 0, videos: 2) == "2 Videos")
    #expect(BatchShareModel.noun(images: 2, videos: 1) == "3 Items")
    #expect(BatchShareModel.sheetTitle(images: 2, videos: 1) == "2 Images and 1 Video")
    #expect(BatchShareModel.sheetTitle(images: 0, videos: 3) == "3 Videos")
    #expect(BatchShareProgressView.count(done: 3, of: 5, bytes: 61_000_000) == "3 of 5 · 61 MB")
  }
}

// MARK: - Background

extension BatchShareModelTests {
  @Test func aCachedBatchReadyInTheBackgroundPresentsOnReturnWithoutTheModal() async throws {
    let server = BatchOriginals()
    let store = makeStore(server)
    for image in images.prefix(2) { _ = try await store.file(for: image.id, in: project) }
    let presenter = FakeSharePresenter()
    let model = makeModel(store, presenter: presenter)
    model.start(requests(2))
    model.isSceneActive = false
    await wait { if case .ready = model.phase { true } else { false } }
    #expect(!model.isShowingModal)
    #expect(presenter.batches.isEmpty)
    model.isSceneActive = true
    #expect(presenter.batches.first?.items.count == 2)
    #expect(handOffItems(model) == nil)
  }

  @Test func aBatchThatFinishesInTheBackgroundWaitsForTheApp() async throws {
    let server = BatchOriginals(holding: [images[0].id])
    let model = makeModel(makeStore(server))
    model.start(requests(2))
    model.modalDidAppear()
    await server.wait { $0.inFlight == 1 }
    model.isSceneActive = false
    server.releaseAll()
    await wait { if case .ready = model.phase { true } else { false } }
    #expect(model.isShowingModal)
    model.isSceneActive = true
    #expect(handOffItems(model) != nil)
  }

  @Test func itemsCutOffInTheBackgroundStartAgainOnEveryReturn() async throws {
    let server = BatchOriginals(holding: [images[0].id, images[1].id, images[2].id])
    let runner = FakeBatchRunner()
    let model = makeModel(makeStore(server), runner: runner)
    model.start(requests(3))
    await server.wait { $0.inFlight == 2 }
    server.release(images[0].id)
    await wait { model.doneCount == 1 }
    await server.wait { $0.inFlight == 2 }

    for round in 1...2 {
      model.isSceneActive = false
      runner.expire()
      await server.wait { $0.inFlight == 0 }
      for _ in 0..<50 { await Task.yield() }
      #expect(model.phase == .working)
      #expect(runner.runs == round)
      model.isSceneActive = true
      await server.wait { $0.inFlight == 2 }
      #expect(runner.runs == round + 1)
    }
    server.releaseAll()
    await wait { handOffItems(model) != nil }
    #expect(server.started(images[0].id) == 1)
  }
}
