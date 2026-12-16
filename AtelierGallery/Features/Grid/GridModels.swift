import Foundation

/// Keeps one `GridModel` per open project, so the viewer pages through the same list the grid shows, and one
/// `RatingEditor` per project for as long as a change in it is unsaved, so a grid opened again shows the change.
final class GridModels {
  private var models: [ProjectID: GridModel] = [:]
  private var editors: [ProjectID: RatingEditor] = [:]
  private var contextID: ObjectIdentifier?

  /// Whether the app is in the foreground, passed on to every rating editor.
  var isSceneActive = true {
    didSet {
      for editor in editors.values { editor.isSceneActive = isSceneActive }
    }
  }

  func model(for project: ProjectID, context: GalleryContext) -> GridModel {
    if contextID != ObjectIdentifier(context) {
      models = [:]
      editors = [:]
      contextID = ObjectIdentifier(context)
    }
    if let model = models[project] { return model }
    let model = GridModel(project: project, context: context, ratings: editor(for: project, context: context))
    models[project] = model
    return model
  }

  /// Drops the models of projects no longer on the navigation stack, and their editors once nothing is unsaved.
  func keep(only projects: Set<ProjectID>) {
    models = models.filter { projects.contains($0.key) }
    editors = editors.filter { projects.contains($0.key) || $0.value.hasUnsavedChanges || $0.value.failure != nil }
  }

  private func editor(for project: ProjectID, context: GalleryContext) -> RatingEditor {
    if let editor = editors[project] { return editor }
    let client = context.client
    let editor = RatingEditor { image, rating in try await client.setRating(rating, for: image, in: project) }
    editor.isSceneActive = isSceneActive
    editors[project] = editor
    return editor
  }
}

extension Route {
  var projectID: ProjectID {
    switch self {
    case .project(let summary): summary.id
    case .viewer(let project, _): project
    }
  }
}
