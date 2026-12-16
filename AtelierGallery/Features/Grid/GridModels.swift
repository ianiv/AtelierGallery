import Foundation

/// Keeps one `GridModel` per open project, so the viewer pages through the same list the grid shows, and one
/// `RatingEditor` per project for as long as the project is open or a change in it is unsaved, so a grid opened again
/// shows the change. A left project's editor goes as soon as its last change is settled, and a grid opened again never
/// shows a failure from before.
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

  /// The open project's model, or a new one showing the filter `filter` returns. `filter` is only called for a new
  /// model, so a view calling this doesn't depend on the filter.
  func model(for project: ProjectID, context: GalleryContext, filter: () -> GalleryFilter) -> GridModel {
    if contextID != ObjectIdentifier(context) {
      for model in models.values { model.stopLoading() }
      models = [:]
      editors = [:]
      contextID = ObjectIdentifier(context)
    }
    let client = context.client
    return model(
      for: project,
      makeModel: { GridModel(project: project, context: context, ratings: $0, filter: filter()) },
      makeEditor: { RatingEditor { image, rating in try await client.setRating(rating, for: image, in: project) } }
    )
  }

  func model(
    for project: ProjectID,
    makeModel: (RatingEditor) -> GridModel,
    makeEditor: () -> RatingEditor
  ) -> GridModel {
    if let model = models[project] { return model }
    let model = makeModel(editor(for: project, make: makeEditor))
    models[project] = model
    return model
  }

  /// Drops the models of projects no longer on the navigation stack, and their editors unless a change is unsaved.
  func keep(only projects: Set<ProjectID>) {
    for (project, model) in models where !projects.contains(project) { model.stopLoading() }
    models = models.filter { projects.contains($0.key) }
    editors = editors.filter { projects.contains($0.key) || $0.value.hasUnsavedChanges }
  }

  private func editor(for project: ProjectID, make: () -> RatingEditor) -> RatingEditor {
    if let editor = editors[project] {
      editor.dismissFailure()
      return editor
    }
    let editor = make()
    editor.isSceneActive = isSceneActive
    editor.onSettled = { [weak self] in self?.dropEditorIfLeft(project) }
    editors[project] = editor
    return editor
  }

  private func dropEditorIfLeft(_ project: ProjectID) {
    guard models[project] == nil, editors[project]?.hasUnsavedChanges == false else { return }
    editors[project] = nil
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
