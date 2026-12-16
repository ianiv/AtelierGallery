import Foundation

/// The last project list seen from a Mac, so the list can show while the Mac is out of reach.
nonisolated enum ProjectsSnapshot {
  @concurrent static func read(from directory: URL) async -> [ProjectSummary]? {
    guard let data = try? Data(contentsOf: fileURL(in: directory)) else { return nil }
    return try? GalleryJSON.decoder().decode(ProjectList.self, from: data).projects
  }

  @concurrent static func write(_ projects: [ProjectSummary], to directory: URL) async {
    guard let data = try? GalleryJSON.encoder().encode(ProjectList(projects: projects)) else { return }
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try? data.write(to: fileURL(in: directory), options: .atomic)
  }

  private static func fileURL(in directory: URL) -> URL {
    directory.appending(component: "projects.json")
  }
}
