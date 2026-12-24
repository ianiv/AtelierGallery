#if DEBUG
import Foundation

nonisolated enum DemoScenario: String, Sendable, CaseIterable {
  case normal = "ok"
  case offline
  case unauthorized
  case forbidden
  case galleryOff = "gallery-off"
  case oldAPI = "old-api"
  case busy
  /// Each original is refused as busy a couple of times, then served.
  case busyOriginal = "busy-original"
  /// Each original is refused as busy until the app gives up once, then served when it tries again.
  case flakyOriginal = "flaky-original"
  case slow
  /// Projects load, but every page of images times out.
  case pagesOffline = "pages-offline"
  /// An older Atelier whose /info lists no capabilities, so ratings can't be changed.
  case noRating = "no-rating"
  /// Every rating change is refused as busy.
  case ratingFails = "rating-fails"
  /// An older Atelier whose /info doesn't list video, so videos show their poster frame only.
  case noVideo = "no-video"
  /// Every video's encode fails.
  case videoFails = "video-fails"
  /// Videos take a while to prepare and to download.
  case videoSlow = "video-slow"
  /// The Mac renders two originals at once and refuses a third as busy, without queueing it.
  case busyBatch = "busy-batch"
  /// Every image at an index that leaves 3 when divided by 7 fails to render the first time it is asked for.
  case batchPartial = "batch-partial"
  /// Pairs of images share a filename.
  case dupNames = "dup-names"
}

/// A made-up Atelier library, served by `DemoServer` at `https://demo.atelier.invalid/gallery/v1`.
nonisolated enum DemoFixtures {
  struct Project: Sendable {
    let name: String
    let isCurrent: Bool
    let imageCount: Int
    let reportsCount: Bool
    let lastModified: Date

    var id: ProjectID { DemoFixtures.projectID(for: name) }
  }

  static let host = "demo.atelier.invalid"
  static let baseURL = URL(string: "https://\(host)/gallery/v1")!
  static let token = "ZGVtbw"
  static let serverName = "Demo Mac"
  static let appVersion = "3.4 (demo)"

  static var pairingLink: PairingLink { PairingLink(name: serverName, baseURL: baseURL, token: token) }

  static var pairingURL: URL {
    var components = URLComponents()
    components.scheme = PairingLink.scheme
    components.host = "connect"
    components.queryItems = [
      URLQueryItem(name: "v", value: "1"),
      URLQueryItem(name: "name", value: serverName),
      URLQueryItem(name: "url", value: baseURL.absoluteString),
      URLQueryItem(name: "token", value: token),
    ]
    return components.url!
  }

  private static let reference = Date(timeIntervalSince1970: 1_797_000_000)

  static let projects: [Project] = [
    Project(name: "Portraits", isCurrent: true, imageCount: 3000, reportsCount: true, lastModified: reference),
    Project(
      name: "Café Interiors",
      isCurrent: false,
      imageCount: 412,
      reportsCount: false,
      lastModified: reference - 86_400 * 2
    ),
    Project(name: "Moodboard", isCurrent: false, imageCount: 36, reportsCount: true, lastModified: reference - 86_400 * 9),
    Project(name: "Empty Ideas", isCurrent: false, imageCount: 0, reportsCount: true, lastModified: reference - 86_400 * 30),
  ]

  static func projectID(for name: String) -> ProjectID {
    let base64 = Data(name.precomposedStringWithCanonicalMapping.utf8).base64EncodedString()
    return ProjectID(
      base64.replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
    )
  }

  static func project(_ id: ProjectID) -> Project? {
    projects.first { $0.id == id }
  }

  static func summary(of project: Project) -> ProjectSummary {
    ProjectSummary(
      id: project.id,
      name: project.name,
      lastModified: project.lastModified,
      isCurrent: project.isCurrent,
      imageCount: project.reportsCount ? project.imageCount : nil,
      coverImageID: project.imageCount > 0 ? imageID(at: 0, in: project) : nil
    )
  }

  /// Index 0 is the newest image; tensor ids fall as the index rises.
  static func imageID(at index: Int, in project: Project) -> ImageID {
    ImageID(String(tensorID(at: index, in: project)))
  }

  static func tensorID(at index: Int, in project: Project) -> Int {
    10_000 + project.imageCount - index
  }

  static func index(of image: ImageID, in project: Project) -> Int? {
    guard let tensorID = Int(image.rawValue) else { return nil }
    let index = 10_000 + project.imageCount - tensorID
    return (0..<project.imageCount).contains(index) ? index : nil
  }

  static func isVideo(at index: Int) -> Bool { index % 17 == 16 }

  private static let prompts = [
    "Portrait of a woman by a rain-streaked window, soft daylight, 35mm film grain",
    "A quiet café corner with terracotta tiles, morning sun through linen curtains",
    "Studio still life of lemons and blue glass, high-key lighting",
    "Night street in Lisbon after rain, reflections of neon, cinematic",
    "Moody bedroom interior, olive walls, brass lamp, evening light",
  ]

  private static let sizes = [(1024, 1024), (832, 1216), (1216, 832), (896, 1152)]

  static func image(at index: Int, in project: Project) -> GalleryImage {
    let video = isVideo(at: index)
    let (width, height) = sizes[index % sizes.count]
    return GalleryImage(
      id: imageID(at: index, in: project),
      kind: video ? .video : .image,
      width: width,
      height: height,
      createdAt: project.lastModified - Double(index) * 97.5,
      prompt: prompts[index % prompts.count],
      negativePrompt: index.isMultiple(of: 3) ? "blurry, low quality" : "",
      model: index.isMultiple(of: 2) ? "H3 Image" : "Ideogram 4.6 dev",
      seed: 1_000_003 &* (index + 7) % 4_294_967_295,
      rating: index % 6,
      isVideo: video,
      video: video ? VideoInfo(durationSeconds: 4.5, frameCount: 108, fps: 24, imported: false) : nil,
      isDepthMap: false
    )
  }
}
#endif
