import Foundation
import Testing

@testable import AtelierGallery

@MainActor
struct ViewerModelTests {
  private func grid(_ project: FakeProject) -> GridModel {
    GridModel(project: ProjectID("UG9ydHJhaXRz"), loadPage: { cursor, limit in try await project.page(cursor: cursor, limit: limit) })
  }

  @Test func aFailedStartCanBeRetried() async {
    let project = FakeProject(count: 300, failure: GalleryError.unreachable(.timedOut), failures: 1)
    let model = ViewerModel(grid: grid(project), start: FakeProject.image(250).id)
    await model.resolveStart()
    #expect(model.startState == .missing(.unreachable(.timedOut)))

    model.retryStart()
    #expect(model.startState == .resolving)
    #expect(model.startAttempt == 1)
    await model.resolveStart()
    #expect(model.startState == .ready)
    #expect(model.currentID == FakeProject.image(250).id)
  }

  @Test func aMissingImageIsNotRetried() async {
    let model = ViewerModel(grid: grid(FakeProject(count: 10)), start: ImageID("missing"))
    await model.resolveStart()
    #expect(model.startState == .missing(nil))
    #expect(!model.canRetryStart)
    model.retryStart()
    #expect(model.startAttempt == 1)
    await model.resolveStart()
    #expect(model.startState == .missing(nil))
  }

  @Test func aStartStoppedByAnUnexpectedFailureCanBeRetried() async {
    let project = FakeProject(count: 300, failure: CocoaError(.fileReadUnknown), failures: 2)
    let model = ViewerModel(grid: grid(project), start: FakeProject.image(250).id)
    await model.resolveStart()
    #expect(model.startState == .missing(nil))
    #expect(model.canRetryStart)

    model.retryStart()
    await model.resolveStart()
    #expect(model.startState == .ready)
  }

  @Test func pageErrorsShowOnceTheViewerIsReady() async {
    let project = FakeProject(count: 300, failure: GalleryError.unreachable(.timedOut), successes: 1)
    let grid = grid(project)
    await grid.loadNextPage()
    await grid.loadNextPage()
    #expect(grid.error == .unreachable(.timedOut))
    let model = ViewerModel(grid: grid, start: FakeProject.image(0).id)
    #expect(model.pageError == .unreachable(.timedOut))
  }

  @Test func aStartThatFailedShowsNoBanner() async {
    let grid = grid(FakeProject(count: 10, failure: GalleryError.unreachable(.timedOut)))
    await grid.loadFirstPage()
    let model = ViewerModel(grid: grid, start: FakeProject.image(0).id)
    #expect(grid.error == .unreachable(.timedOut))
    #expect(model.pageError == nil)
  }

  @Test func positionCountsOnlyFilteredImages() async {
    let project = FakeProject(count: 1200, image: { FakeProject.mixed($0) })
    let grid = GridModel(
      project: ProjectID("UG9ydHJhaXRz"),
      loadPage: { cursor, limit in try await project.page(cursor: cursor, limit: limit) },
      filter: GalleryFilter(ratings: [5])
    )
    await grid.loadFirstPage()
    let model = ViewerModel(grid: grid, start: FakeProject.image(11).id)
    #expect(model.positionText == "2 of 200")
  }

  @Test func anImageOutsideTheFilterIsMissing() async {
    let project = FakeProject(count: 60, image: { FakeProject.mixed($0) })
    let grid = GridModel(
      project: ProjectID("UG9ydHJhaXRz"),
      loadPage: { cursor, limit in try await project.page(cursor: cursor, limit: limit) },
      filter: GalleryFilter(ratings: [5])
    )
    let model = ViewerModel(grid: grid, start: FakeProject.image(4).id)
    await model.resolveStart()
    #expect(model.startState == .missing(nil))
    #expect(!model.canRetryStart)
  }
}

@MainActor
struct LazyBoxTests {
  @Test func makesTheValueOnce() {
    let box = LazyBox<Int>()
    var made = 0
    let first = box {
      made += 1
      return 1
    }
    let second = box {
      made += 1
      return 2
    }
    #expect(first == 1)
    #expect(second == 1)
    #expect(made == 1)
  }
}

@MainActor
struct GalleryImageAccessibilityTests {
  @Test func summaryIsShortAndLeavesThePromptOut() {
    let image = FakeProject.image(3)
    #expect(image.accessibilitySummary.hasPrefix("Image, "))
    #expect(!image.accessibilitySummary.contains(image.prompt))
  }

  @Test func summarySpellsOutAVideosDuration() {
    let still = FakeProject.image(3)
    let video = GalleryImage(
      id: still.id, kind: .video, width: 1024, height: 1024, createdAt: still.createdAt, prompt: still.prompt,
      negativePrompt: "", model: "LTX", seed: 3, rating: 0, isVideo: true,
      video: VideoInfo(durationSeconds: 11.6, frameCount: 290, fps: 25, imported: false), isDepthMap: false
    )
    #expect(video.accessibilitySummary.hasPrefix("Video, 12 seconds, "))
  }
}
