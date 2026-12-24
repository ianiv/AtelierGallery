#if DEBUG
import Foundation
import Synchronization
import UIKit

nonisolated struct DemoResponse: Sendable {
  var status: Int
  var headers: [String: String] = [:]
  var body = Data()
  /// How long the server works before it answers, on top of the network latency.
  var renderTime: Duration = .zero
  /// How long the body takes to arrive, sent in chunks so download progress moves.
  var transferTime: Duration = .zero
}

/// Answers gallery API requests the way contract v1 describes, from `DemoFixtures`.
nonisolated struct DemoServer: Sendable {
  static let shared = DemoServer(
    scenario: LaunchOptions.current.scenario,
    latency: LaunchOptions.current.latency,
    originalTime: LaunchOptions.current.originalTime
  )

  /// In the busy-original scenario, how many times each original is refused before it is served.
  static let busyOriginalRefusals = 2
  /// In the flaky-original scenario, one more refusal than the app's retries.
  static let flakyOriginalRefusals = OriginalStore.maxRetries + 1

  let scenario: DemoScenario
  let latency: Duration
  /// How long an original takes, split evenly between rendering it and sending it.
  let originalTime: Duration
  private let originalRequests = RequestCounter()
  private let rendering = RenderCounter()
  let videoRequests = RequestCounter()
  private let ratings = RatingOverrides()

  init(scenario: DemoScenario, latency: Duration, originalTime: Duration = .zero) {
    self.scenario = scenario
    self.latency = latency
    self.originalTime = originalTime
  }

  var effectiveLatency: Duration { scenario == .slow ? latency + .seconds(2) : latency }

  func respond(to request: URLRequest) async throws(URLError) -> DemoResponse {
    if scenario == .offline { throw URLError(.cannotFindHost) }
    guard request.value(forHTTPHeaderField: "Authorization") == "Bearer \(DemoFixtures.token)", scenario != .unauthorized
    else { return DemoResponse(status: 401) }
    if scenario == .forbidden { return DemoResponse(status: 403) }
    guard let url = request.url else { return error(404, "not_found", "Not found.") }
    if scenario == .galleryOff { return error(404, "not_found", "Not found.") }
    let basePath = DemoFixtures.baseURL.path()
    let path = url.path()
    guard path.hasPrefix(basePath) else { return error(404, "not_found", "Not found.") }
    let parts = path.dropFirst(basePath.count).split(separator: "/").map(String.init)
    let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    if scenario == .pagesOffline, parts.count == 3, parts[2] == "images" { throw URLError(.timedOut) }
    let isRating = parts.count == 5 && parts[4] == "rating"
    let method = request.httpMethod ?? "GET"
    if isRating, method != "PUT" {
      var response = error(405, "method_not_allowed", "Use PUT to set a rating.")
      response.headers["Allow"] = "PUT"
      return response
    }
    if !isRating, method != "GET", method != "HEAD" {
      var response = error(405, "method_not_allowed", "Only GET and HEAD are supported.")
      response.headers["Allow"] = "GET, HEAD"
      return response
    }
    return await route(parts, query: query, body: isRating ? Self.body(of: request) : nil, request: request)
  }

  private func route(_ parts: [String], query: [URLQueryItem], body: Data?, request: URLRequest) async -> DemoResponse {
    func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
    if parts == ["info"] { return info() }
    if parts == ["projects"] { return json(ProjectList(projects: DemoFixtures.projects.map(DemoFixtures.summary))) }
    guard parts.count >= 3, parts[0] == "projects", parts[2] == "images",
      let project = DemoFixtures.project(ProjectID(parts[1]))
    else { return error(404, "project_not_found", "No such project.") }
    if parts.count == 3 {
      return page(in: project, cursor: value("cursor"), limit: value("limit"))
    }
    guard let index = DemoFixtures.index(of: ImageID(parts[3]), in: project) else {
      return error(404, "image_not_found", "No such image.")
    }
    switch parts.dropFirst(4).first {
    case nil where parts.count == 4:
      return json(image(at: index, in: project))
    case "rating" where parts.count == 5:
      return setRating(at: index, in: project, body: body ?? Data())
    case "thumbnail" where parts.count == 5:
      let size = value("size").flatMap(ThumbnailSize.init(rawValue:)) ?? .large
      return thumbnail(at: index, in: project, size: size)
    case "original" where parts.count == 5:
      return await original(at: index, in: project)
    case "video" where parts.count == 5:
      return await video(at: index, in: project, ifNoneMatch: request.value(forHTTPHeaderField: "If-None-Match"))
    default:
      return error(404, "not_found", "Not found.")
    }
  }

  private func info() -> DemoResponse {
    json(
      ServerInfo(
        api: ServerInfo.expectedAPI,
        version: scenario == .oldAPI ? 2 : ServerInfo.supportedVersion,
        serverName: DemoFixtures.serverName,
        appVersion: DemoFixtures.appVersion,
        thumbnailSizes: ThumbnailSize.allCases.map(\.rawValue),
        capabilities: (scenario == .noRating ? [] : [ServerInfo.ratingCapability])
          + (scenario == .noVideo ? [] : [ServerInfo.videoCapability])
      )
    )
  }

  /// A fixture image with any rating set through the demo since launch.
  private func image(at index: Int, in project: DemoFixtures.Project) -> GalleryImage {
    var image = DemoFixtures.image(at: index, in: project)
    if let rating = ratings.rating(for: "\(project.id)/\(image.id)") { image.rating = rating }
    return image
  }

  private func setRating(at index: Int, in project: DemoFixtures.Project, body: Data) -> DemoResponse {
    if scenario == .ratingFails {
      var response = error(503, "busy", "The project is still loading.")
      response.headers["Retry-After"] = "1"
      return response
    }
    guard body.count <= 256 else { return error(413, "payload_too_large", "The body is too large.") }
    guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
      let number = object["rating"] as? NSNumber, !CFNumberIsFloatType(number),
      CFGetTypeID(number) != CFBooleanGetTypeID(), (0...5).contains(number.intValue)
    else { return error(400, "bad_request", "rating must be an integer from 0 to 5.") }
    let id = DemoFixtures.imageID(at: index, in: project)
    ratings.set(number.intValue, for: "\(project.id)/\(id)")
    return json(image(at: index, in: project))
  }

  /// URLProtocol hands the body over as a stream; `httpBody` is nil by then.
  private static func body(of request: URLRequest) -> Data {
    if let body = request.httpBody { return body }
    guard let stream = request.httpBodyStream else { return Data() }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 1024)
    while stream.hasBytesAvailable {
      let count = stream.read(&buffer, maxLength: buffer.count)
      guard count > 0 else { break }
      data.append(buffer, count: count)
    }
    return data
  }

  private func page(in project: DemoFixtures.Project, cursor: String?, limit: String?) -> DemoResponse {
    let limit = limit.flatMap(Int.init) ?? 100
    guard (1...500).contains(limit) else { return error(400, "bad_request", "limit must be 1...500.") }
    var start = 0
    if let cursor {
      guard let tensorID = Self.tensorID(fromCursor: cursor) else { return error(400, "bad_request", "Malformed cursor.") }
      start = max(10_000 + project.imageCount - tensorID + 1, 0)
    }
    let end = min(start + limit, project.imageCount)
    let images = start < end ? (start..<end).map { image(at: $0, in: project) } : []
    let next = end < project.imageCount ? images.last.map(Self.cursor(after:)) : nil
    return json(ImagePage(images: images, nextCursor: next, total: project.imageCount))
  }

  static func cursor(after image: GalleryImage) -> String {
    let micros = Int64(image.createdAt.timeIntervalSince1970 * 1_000_000)
    let raw = Data("v1:\(micros):\(image.id.rawValue)".utf8).base64EncodedString()
    return raw.replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
  }

  static func tensorID(fromCursor cursor: String) -> Int? {
    var base64 = cursor.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
    guard let data = Data(base64Encoded: base64), let text = String(data: data, encoding: .utf8) else { return nil }
    let parts = text.split(separator: ":")
    guard parts.count == 3, parts[0] == "v1", Int64(parts[1]) != nil else { return nil }
    return Int(parts[2])
  }

  private func thumbnail(at index: Int, in project: DemoFixtures.Project, size: ThumbnailSize) -> DemoResponse {
    let image = DemoFixtures.image(at: index, in: project)
    let shortSide = size == .small ? 384.0 : 1024.0
    let rendered = Self.render(image, index: index, shortSide: shortSide)
    let data = rendered.jpegData(compressionQuality: size == .small ? 0.5 : 0.75) ?? Data()
    return DemoResponse(
      status: 200,
      headers: [
        "Content-Type": "image/jpeg",
        "Cache-Control": "private, max-age=31536000, immutable",
        "ETag": "\"t-\(project.id)-\(image.id)-\(size.rawValue)\"",
      ],
      body: data
    )
  }

  /// In the batch-partial scenario, whether the original at `index` fails this time.
  static func failsInBatchPartial(index: Int, request: Int) -> Bool {
    index % 7 == 3 && request == 1
  }

  private func original(at index: Int, in project: DemoFixtures.Project) async -> DemoResponse {
    let image = DemoFixtures.image(at: index, in: project)
    let requests = originalRequests.count("\(project.id)/\(image.id)")
    if scenario == .batchPartial, Self.failsInBatchPartial(index: index, request: requests) {
      return error(500, "render_failed", "Atelier couldn't render this image.")
    }
    if scenario == .busyBatch {
      guard rendering.begin(limit: 2) else {
        var response = error(503, "busy", "Atelier is rendering other originals.")
        response.headers["Retry-After"] = "1"
        return response
      }
      defer { rendering.end() }
      try? await Task.sleep(for: originalTime / 2)
    }
    let refusals =
      switch scenario {
      case .busyOriginal: Self.busyOriginalRefusals
      case .flakyOriginal: Self.flakyOriginalRefusals
      default: 0
      }
    if scenario == .busy || requests <= refusals {
      var response = error(503, "busy", "Atelier is rendering other originals.")
      response.headers["Retry-After"] = scenario == .busy ? "2" : "1"
      return response
    }
    let rendered = Self.render(image, index: index, shortSide: 2048 / max(image.aspectRatio, 1 / image.aspectRatio))
    let data = rendered.cgImage.flatMap {
      DemoPNG.encode($0, prompt: image.prompt, model: image.model, seed: UInt32(truncatingIfNeeded: image.seed))
    }
    var headers = [
      "Content-Type": "image/png",
      "Content-Disposition": Self.contentDisposition(originalName(at: index, image: image, in: project)),
    ]
    if image.isVideo { headers["X-Atelier-Poster"] = "1" }
    return DemoResponse(
      status: 200,
      headers: headers,
      body: data ?? Data(),
      renderTime: scenario == .busyBatch ? .zero : originalTime / 2,
      transferTime: originalTime / 2
    )
  }

  private func originalName(at index: Int, image: GalleryImage, in project: DemoFixtures.Project) -> String {
    scenario == .dupNames ? "\(project.name) \(index / 2).png" : "\(project.name) \(index)-\(image.seed).png"
  }

  static func contentDisposition(_ name: String) -> String {
    let ascii = String(name.unicodeScalars.map { $0.isASCII ? Character($0) : "_" })
    let encoded = name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ascii
    return "attachment; filename=\"\(ascii)\"; filename*=UTF-8''\(encoded)"
  }

  func json(_ value: some Encodable) -> DemoResponse {
    let body = (try? GalleryJSON.encoder().encode(value)) ?? Data()
    return DemoResponse(status: 200, headers: ["Content-Type": "application/json", "Cache-Control": "no-store"], body: body)
  }

  func error(_ status: Int, _ code: String, _ message: String) -> DemoResponse {
    let body = APIErrorBody(error: .init(code: code, message: message))
    var response = json(body)
    response.status = status
    return response
  }

  static func render(_ image: GalleryImage, index: Int, shortSide: Double) -> UIImage {
    let aspect = image.aspectRatio
    let size = aspect >= 1 ? CGSize(width: shortSide * aspect, height: shortSide) : CGSize(width: shortSide, height: shortSide / aspect)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    let hue = Double(((Int(image.id.rawValue) ?? index) * 37) % 360) / 360
    let top = UIColor(hue: hue, saturation: 0.55, brightness: 0.85, alpha: 1)
    let bottom = UIColor(hue: (hue + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.7, brightness: 0.45, alpha: 1)
    return UIGraphicsImageRenderer(size: size, format: format).image { context in
      let colors = [top.cgColor, bottom.cgColor] as CFArray
      if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
        context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
      }
      let label = "\(index + 1)" as NSString
      let attributes: [NSAttributedString.Key: Any] = [
        .font: UIFont.systemFont(ofSize: min(size.width, size.height) * 0.28, weight: .bold),
        .foregroundColor: UIColor.white.withAlphaComponent(0.85),
      ]
      let textSize = label.size(withAttributes: attributes)
      label.draw(
        at: CGPoint(x: (size.width - textSize.width) / 2, y: (size.height - textSize.height) / 2),
        withAttributes: attributes
      )
    }
  }
}

/// Ratings set through the demo server, by "project/image", shared by every copy of a `DemoServer`.
private nonisolated final class RatingOverrides: Sendable {
  private let ratings = Mutex<[String: Int]>([:])

  func rating(for key: String) -> Int? {
    ratings.withLock { $0[key] }
  }

  func set(_ rating: Int, for key: String) {
    ratings.withLock { $0[key] = rating }
  }
}

/// How many originals the demo Mac is rendering, shared by every copy of a `DemoServer`.
nonisolated final class RenderCounter: Sendable {
  private let count = Mutex(0)

  /// Starts a render unless `limit` are already running.
  func begin(limit: Int) -> Bool {
    count.withLock { count in
      guard count < limit else { return false }
      count += 1
      return true
    }
  }

  func end() {
    count.withLock { $0 -= 1 }
  }
}

/// Counts requests per path, shared by every copy of a `DemoServer`.
nonisolated final class RequestCounter: Sendable {
  private let counts = Mutex<[String: Int]>([:])

  /// Records one more request for `path` and returns how many there have been.
  func count(_ path: String) -> Int {
    counts.withLock { counts in
      counts[path, default: 0] += 1
      return counts[path, default: 0]
    }
  }
}
#endif
