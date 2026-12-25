import Foundation
import Testing

@testable import AtelierGallery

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
    model.modalDidAppear()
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
