import Foundation
import Testing

@testable import AtelierGallery

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct GridModelsTests {
  private let clock = ManualClock()
  private let grids = GridModels()
  private let project = ProjectID("UG9ydHJhaXRz")
  private let other = ProjectID("T3RoZXI")
  private let first = FakeProject.image(0).id
  private let second = FakeProject.image(1).id

  private func open(_ project: ProjectID, _ server: FakeRatingServer) async -> GridModel {
    let pages = FakeProject(count: 20)
    let clock = clock
    let model = grids.model(
      for: project,
      makeModel: { editor in
        GridModel(
          project: project,
          loadPage: { cursor, limit in try await pages.page(cursor: cursor, limit: limit) },
          ratings: editor
        )
      },
      makeEditor: {
        RatingEditor(
          write: { image, rating in try await server.write(image, rating) },
          clock: clock,
          runInBackground: { _, operation in try await operation() }
        )
      }
    )
    await model.loadFirstPage()
    return model
  }

  private func wait(until condition: () -> Bool) async {
    while !condition() { await Task.yield() }
  }

  /// Lets the debounce of `sleepers` changes run out, then waits for `writes` writes in all.
  private func settle(_ server: FakeRatingServer, sleepers: Int = 1, writes: Int) async {
    await clock.waitForSleepers(sleepers)
    clock.advance(by: RatingEditor.debounce)
    await wait { server.writes.count >= writes }
  }

  @Test func keepsTheModelsOfOpenProjects() async {
    let server = FakeRatingServer()
    let model = await open(project, server)
    let left = await open(other, server)
    grids.keep(only: [project])
    #expect(await open(project, server) === model)
    #expect(await open(other, server) !== left)
  }

  @Test func dropsTheEditorOfALeftProjectWithNothingUnsaved() async {
    let server = FakeRatingServer()
    let model = await open(project, server)
    grids.keep(only: [])
    #expect(await open(project, server).ratings !== model.ratings)
  }

  @Test func keepsTheEditorOfALeftProjectUntilItsChangeIsSaved() async {
    let server = FakeRatingServer(holds: true)
    let model = await open(project, server)
    let editor = model.ratings
    editor.set(4, for: first)
    await settle(server, writes: 1)
    grids.keep(only: [])

    let reopened = await open(project, server)
    #expect(reopened.ratings === editor)
    #expect(reopened.image(withID: first)?.rating == 4)

    grids.keep(only: [])
    server.stopHolding()
    server.release()
    await wait { !editor.hasUnsavedChanges }
    #expect(await open(project, server).ratings !== editor)
  }

  @Test func aFailureOnALeftProjectLeavesNoEditorBehind() async {
    let server = FakeRatingServer(outcomes: [GalleryError.forbidden], holds: true)
    let model = await open(project, server)
    let editor = model.ratings
    editor.set(4, for: first)
    await settle(server, writes: 1)
    grids.keep(only: [])
    server.stopHolding()
    server.release()
    await wait { editor.failure != nil }

    let reopened = await open(project, server)
    #expect(reopened.ratings !== editor)
    #expect(reopened.ratings.failure == nil)
    #expect(reopened.image(withID: first)?.rating == 0)
  }

  @Test func aFailureOnALeftProjectLeavesNoBannerOnReopen() async {
    let server = FakeRatingServer(outcomes: [GalleryError.forbidden], holds: true)
    let model = await open(project, server)
    let editor = model.ratings
    editor.set(4, for: first)
    editor.set(2, for: second)
    await settle(server, sleepers: 2, writes: 2)
    await wait { server.waiting == 2 }
    grids.keep(only: [])
    server.release()
    await wait { editor.failure != nil }
    #expect(editor.hasUnsavedChanges, "The other change is still on its way")

    let reopened = await open(project, server)
    #expect(reopened.ratings === editor)
    #expect(reopened.ratings.failure == nil)
    server.stopHolding()
    server.release()
    await wait { !editor.hasUnsavedChanges }
    #expect(reopened.ratings.failure == nil)
  }

  @Test func leavingAProjectStopsItsFullLoad() async {
    let pages = FakeProject(count: 1200, holdsRequests: true)
    let model = grids.model(
      for: project,
      makeModel: { editor in
        GridModel(
          project: project,
          loadPage: { cursor, limit in try await pages.page(cursor: cursor, limit: limit) },
          ratings: editor,
          filter: GalleryFilter(kind: .videos)
        )
      },
      makeEditor: { RatingEditor(write: RatingEditor.readOnly) }
    )
    let load = Task { await model.loadFirstPage() }
    await pages.waitUntilHolding()
    grids.keep(only: [])
    pages.release()
    await load.value
    #expect(model.allImages.isEmpty)
    #expect(model.loadState == .idle)
    #expect(pages.cursors == [nil])
  }
}
