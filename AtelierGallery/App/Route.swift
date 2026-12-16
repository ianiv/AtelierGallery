import Foundation

/// Navigation stack destinations.
nonisolated enum Route: Hashable, Sendable {
  case project(ProjectSummary)
  case viewer(ProjectID, start: ImageID)
}
