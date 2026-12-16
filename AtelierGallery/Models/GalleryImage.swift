import Foundation

nonisolated struct GalleryImage: Codable, Hashable, Identifiable, Sendable {
  enum Kind: String, Codable, Hashable, Sendable {
    case image
    case video

    init(from decoder: any Decoder) throws {
      let raw = try decoder.singleValueContainer().decode(String.self)
      self = Kind(rawValue: raw) ?? .image
    }
  }

  let id: ImageID
  let kind: Kind
  let width: Int
  let height: Int
  let createdAt: Date
  let prompt: String
  let negativePrompt: String
  let model: String
  let seed: Int
  /// 0 for unrated, otherwise 1...5 stars.
  var rating: Int
  let isVideo: Bool
  let video: VideoInfo?
  let isDepthMap: Bool

  enum CodingKeys: String, CodingKey {
    case id
    case kind
    case width
    case height
    case createdAt = "created_at"
    case prompt
    case negativePrompt = "negative_prompt"
    case model
    case seed
    case rating
    case isVideo = "is_video"
    case video
    case isDepthMap = "is_depth_map"
  }

  /// Width over height; the server's width and height describe the aspect, not the original's pixel size.
  var aspectRatio: Double {
    guard width > 0, height > 0 else { return 1 }
    return Double(width) / Double(height)
  }
}

nonisolated struct VideoInfo: Codable, Hashable, Sendable {
  let durationSeconds: Double
  let frameCount: Int
  let fps: Double
  let imported: Bool

  enum CodingKeys: String, CodingKey {
    case durationSeconds = "duration_seconds"
    case frameCount = "frame_count"
    case fps
    case imported
  }
}

nonisolated struct ImagePage: Codable, Hashable, Sendable {
  let images: [GalleryImage]
  let nextCursor: String?
  let total: Int

  enum CodingKeys: String, CodingKey {
    case images
    case nextCursor = "next_cursor"
    case total
  }
}

nonisolated struct APIErrorBody: Codable, Hashable, Sendable {
  struct Detail: Codable, Hashable, Sendable {
    let code: String
    let message: String
  }

  let error: Detail
}
