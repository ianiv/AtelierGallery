import Foundation
import Observation

@Observable
final class ProjectsModel {
  enum LoadState: Equatable {
    case idle
    case loading
    case loaded
    case failed(GalleryError)
  }

  let context: GalleryContext
  private(set) var projects: [ProjectSummary] = []
  private(set) var loadState = LoadState.idle
  /// True while the list on screen came from the last session rather than the Mac.
  private(set) var isShowingSnapshot = false

  init(context: GalleryContext) {
    self.context = context
  }

  var error: GalleryError? {
    if case .failed(let error) = loadState { error } else { nil }
  }

  func load() async {
    if projects.isEmpty, let snapshot = await ProjectsSnapshot.read(from: context.listingsDirectory) {
      projects = snapshot
      isShowingSnapshot = true
    }
    await refresh()
  }

  func refresh() async {
    loadState = .loading
    do {
      let fresh = try await context.client.projects()
      projects = fresh
      isShowingSnapshot = false
      loadState = .loaded
      await ProjectsSnapshot.write(fresh, to: context.listingsDirectory)
    } catch let error as GalleryError {
      loadState = .failed(error)
    } catch {
      loadState = projects.isEmpty ? .idle : .loaded
    }
  }
}
