import Foundation

/// Keeps one `GridModel` per open project, so the viewer pages through the same list the grid shows.
final class GridModels {
  private var models: [ProjectID: GridModel] = [:]
  private var contextID: ObjectIdentifier?

  func model(for project: ProjectID, context: GalleryContext) -> GridModel {
    if contextID != ObjectIdentifier(context) {
      models = [:]
      contextID = ObjectIdentifier(context)
    }
    if let model = models[project] { return model }
    let model = GridModel(project: project, context: context)
    models[project] = model
    return model
  }

  /// Drops the models of projects no longer on the navigation stack.
  func keep(only projects: Set<ProjectID>) {
    models = models.filter { projects.contains($0.key) }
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
