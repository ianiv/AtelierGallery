import SwiftUI

/// Stands in for the project grid.
struct ProjectPlaceholderView: View {
  let project: ProjectSummary
  let context: GalleryContext

  @State private var total: Int?
  @State private var error: GalleryError?

  var body: some View {
    Group {
      if let error {
        ContentUnavailableView {
          Label(error.title, systemImage: error.symbolName)
        } description: {
          Text(error.explanation)
        }
      } else {
        ContentUnavailableView {
          Label(project.name, systemImage: "square.grid.3x3")
        } description: {
          Text(total.map { $0 == 1 ? "1 image" : "\($0.formatted()) images" } ?? "Counting images…")
        }
      }
    }
    .navigationTitle(project.name)
    .navigationBarTitleDisplayMode(.inline)
    .task {
      do {
        total = try await context.client.images(in: project.id, limit: 1).total
      } catch let error as GalleryError {
        self.error = error
      } catch {
        return
      }
    }
  }
}
