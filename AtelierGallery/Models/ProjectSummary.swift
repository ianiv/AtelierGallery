import Foundation

nonisolated struct ProjectSummary: Codable, Hashable, Identifiable, Sendable {
  let id: ProjectID
  let name: String
  let lastModified: Date
  let isCurrent: Bool
  let imageCount: Int?
  let coverImageID: ImageID?

  enum CodingKeys: String, CodingKey {
    case id
    case name
    case lastModified = "last_modified"
    case isCurrent = "is_current"
    case imageCount = "image_count"
    case coverImageID = "cover_image_id"
  }
}

nonisolated struct ProjectList: Codable, Hashable, Sendable {
  let projects: [ProjectSummary]
}
