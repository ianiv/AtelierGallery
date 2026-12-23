import Foundation
import Synchronization

/// The gallery API, contract v1.3. Every method throws `GalleryError` or `CancellationError`.
nonisolated final class GalleryClient: Sendable {
  let endpoint: GalleryEndpoint
  private let session: URLSession

  init(endpoint: GalleryEndpoint, session: URLSession = GallerySession.shared) {
    self.endpoint = endpoint
    self.session = session
  }

  /// Also checks that the server speaks a version of the API this app understands.
  @concurrent func info() async throws -> ServerInfo {
    let request = makeRequest(["info"], timeout: GallerySession.infoTimeout)
    let data = try await data(for: request, notFoundMeansDisabled: true)
    struct Probe: Decodable {
      let api: String?
      let version: Int?
    }
    let probe = try decode(Probe.self, from: data)
    guard probe.api == ServerInfo.expectedAPI, probe.version == ServerInfo.supportedVersion else {
      throw GalleryError.incompatibleAPI(api: probe.api ?? "", version: probe.version ?? 0)
    }
    return try decode(ServerInfo.self, from: data)
  }

  /// Newest first.
  @concurrent func projects() async throws -> [ProjectSummary] {
    let data = try await data(for: makeRequest(["projects"]), notFoundMeansDisabled: true)
    return try decode(ProjectList.self, from: data).projects
  }

  @concurrent func images(in project: ProjectID, cursor: String? = nil, limit: Int = 200) async throws -> ImagePage {
    var query = [URLQueryItem(name: "limit", value: String(min(max(limit, 1), 500)))]
    if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
    let request = makeRequest(["projects", project.rawValue, "images"], query: query)
    return try decode(ImagePage.self, from: try await data(for: request, notFoundMeansDisabled: false))
  }

  @concurrent func image(_ image: ImageID, in project: ProjectID) async throws -> GalleryImage {
    let request = makeRequest(["projects", project.rawValue, "images", image.rawValue])
    return try decode(GalleryImage.self, from: try await data(for: request, notFoundMeansDisabled: false))
  }

  /// Sets an image's star rating, 1...5, or clears it with 0, and returns the image as the Mac now has it.
  @concurrent func setRating(_ rating: Int, for image: ImageID, in project: ProjectID) async throws -> GalleryImage {
    let body: Data
    do {
      body = try JSONEncoder().encode(RatingBody(rating: rating))
    } catch {
      throw GalleryError.invalidResponse("Couldn't encode the rating.")
    }
    let request = makeRequest(
      ["projects", project.rawValue, "images", image.rawValue, "rating"],
      method: "PUT",
      body: body
    )
    return try decode(GalleryImage.self, from: try await data(for: request, notFoundMeansDisabled: false))
  }

  /// JPEG bytes, undecoded.
  @concurrent func thumbnailData(_ image: ImageID, in project: ProjectID, size: ThumbnailSize) async throws -> Data {
    let request = makeRequest(
      ["projects", project.rawValue, "images", image.rawValue, "thumbnail"],
      query: [URLQueryItem(name: "size", value: size.rawValue)],
      accept: "image/jpeg"
    )
    return try await data(for: request, notFoundMeansDisabled: false)
  }

  /// Downloads the full-resolution PNG into `directory`, named from the server's Content-Disposition,
  /// replacing any file already there. `progress` is called with 0...1 on an arbitrary thread.
  @concurrent func downloadOriginal(
    _ image: ImageID,
    in project: ProjectID,
    into directory: URL,
    progress: (@Sendable (Double) -> Void)? = nil
  ) async throws -> OriginalFile {
    let request = makeRequest(
      ["projects", project.rawValue, "images", image.rawValue, "original"],
      timeout: GallerySession.originalTimeout,
      accept: "image/png"
    )
    let delegate = DownloadDelegate(progress: progress)
    defer { delegate.finish() }
    let temporaryURL: URL
    let response: URLResponse
    do {
      (temporaryURL, response) = try await session.download(for: request, delegate: delegate)
    } catch {
      throw GalleryError.mapTransport(error)
    }
    defer { try? FileManager.default.removeItem(at: temporaryURL) }
    guard let http = response as? HTTPURLResponse else { throw GalleryError.invalidResponse("Not an HTTP response.") }
    guard (200..<300).contains(http.statusCode) else {
      let body = (try? Data(contentsOf: temporaryURL)) ?? Data()
      throw GalleryError(
        status: http.statusCode,
        body: body,
        retryAfter: http.value(forHTTPHeaderField: "Retry-After"),
        notFoundMeansDisabled: false
      )
    }
    let filename =
      ContentDisposition.filename(from: http.value(forHTTPHeaderField: "Content-Disposition")) ?? "\(image.rawValue).png"
    let destination = directory.appending(component: filename)
    do {
      let manager = FileManager.default
      try manager.createDirectory(at: directory, withIntermediateDirectories: true)
      if manager.fileExists(atPath: destination.path(percentEncoded: false)) {
        try manager.removeItem(at: destination)
      }
      try manager.moveItem(at: temporaryURL, to: destination)
    } catch {
      throw GalleryError.storageFailure(error.localizedDescription)
    }
    progress?(1)
    return OriginalFile(
      url: destination,
      filename: filename,
      isPoster: http.value(forHTTPHeaderField: "X-Atelier-Poster") == "1"
    )
  }

  /// Asks for a video's file. While the Mac is still encoding it the answer is `.preparing`, and the caller asks
  /// again after the server's Retry-After. A finished file is downloaded into `directory`, named from the server's
  /// Content-Disposition. `progress` is called with 0...1 on an arbitrary thread, only while a file arrives.
  @concurrent func video(
    _ image: ImageID,
    in project: ProjectID,
    into directory: URL,
    ifNoneMatch etag: String? = nil,
    progress: (@Sendable (Double) -> Void)? = nil
  ) async throws -> VideoResponse {
    var request = makeRequest(
      ["projects", project.rawValue, "images", image.rawValue, "video"],
      timeout: GallerySession.originalTimeout,
      accept: "video/mp4, video/quicktime, application/json"
    )
    if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
    let delegate = DownloadDelegate(progress: progress)
    defer { delegate.finish() }
    let temporaryURL: URL
    let response: URLResponse
    do {
      (temporaryURL, response) = try await session.download(for: request, delegate: delegate)
    } catch {
      let mapped = GalleryError.mapTransport(error)
      if delegate.fileStarted, let failure = mapped as? GalleryError, failure.isConnectivityProblem {
        throw GalleryError.downloadInterrupted
      }
      throw mapped
    }
    defer { try? FileManager.default.removeItem(at: temporaryURL) }
    guard let http = response as? HTTPURLResponse else { throw GalleryError.invalidResponse("Not an HTTP response.") }
    let retryAfter = http.value(forHTTPHeaderField: "Retry-After")
    switch http.statusCode {
    case 200:
      break
    case 202:
      let body = (try? Data(contentsOf: temporaryURL)) ?? Data()
      let preparing = try decode(VideoPreparingBody.self, from: body)
      return .preparing(progress: preparing.progress.map { min(max($0, 0), 1) }, retryAfter: RetryAfter.parse(retryAfter))
    case 304:
      return .notModified
    default:
      let body = (try? Data(contentsOf: temporaryURL)) ?? Data()
      throw GalleryError(status: http.statusCode, body: body, retryAfter: retryAfter, notFoundMeansDisabled: false)
    }
    let filename =
      ContentDisposition.filename(from: http.value(forHTTPHeaderField: "Content-Disposition"))
      ?? "\(image.rawValue).\(http.mimeType == "video/quicktime" ? "mov" : "mp4")"
    let destination = directory.appending(component: filename)
    do {
      let manager = FileManager.default
      try manager.createDirectory(at: directory, withIntermediateDirectories: true)
      if manager.fileExists(atPath: destination.path(percentEncoded: false)) {
        try manager.removeItem(at: destination)
      }
      try manager.moveItem(at: temporaryURL, to: destination)
    } catch {
      throw GalleryError.storageFailure(error.localizedDescription)
    }
    progress?(1)
    return .file(
      OriginalFile(url: destination, filename: filename, isPoster: false),
      etag: http.value(forHTTPHeaderField: "ETag")
    )
  }

  // MARK: - Plumbing

  private func makeRequest(
    _ path: [String],
    query: [URLQueryItem] = [],
    timeout: TimeInterval = GallerySession.requestTimeout,
    accept: String = "application/json",
    method: String = "GET",
    body: Data? = nil
  ) -> URLRequest {
    var url = endpoint.baseURL
    for component in path { url.append(component: component) }
    if !query.isEmpty { url.append(queryItems: query) }
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
    request.httpMethod = method
    request.setValue("Bearer \(endpoint.token)", forHTTPHeaderField: "Authorization")
    request.setValue(accept, forHTTPHeaderField: "Accept")
    if let body {
      request.httpBody = body
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }
    return request
  }

  private func data(for request: URLRequest, notFoundMeansDisabled: Bool) async throws -> Data {
    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await session.data(for: request, delegate: RedirectRefusal.shared)
    } catch {
      throw GalleryError.mapTransport(error)
    }
    guard let http = response as? HTTPURLResponse else { throw GalleryError.invalidResponse("Not an HTTP response.") }
    guard (200..<300).contains(http.statusCode) else {
      throw GalleryError(
        status: http.statusCode,
        body: data,
        retryAfter: http.value(forHTTPHeaderField: "Retry-After"),
        notFoundMeansDisabled: notFoundMeansDisabled
      )
    }
    return data
  }

  private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
    do {
      return try GalleryJSON.decoder().decode(type, from: data)
    } catch {
      throw GalleryError.invalidResponse("Couldn't read \(T.self).")
    }
  }
}

private nonisolated struct RatingBody: Encodable {
  let rating: Int
}

private nonisolated struct VideoPreparingBody: Decodable {
  let progress: Double?
}

/// What the Mac said about a video.
nonisolated enum VideoResponse: Hashable, Sendable {
  /// The whole file, downloaded.
  case file(OriginalFile, etag: String?)
  /// The Mac is encoding it; ask again after `retryAfter`. `progress` is 0...1 when the Mac knows it.
  case preparing(progress: Double?, retryAfter: Duration?)
  /// The file named by `ifNoneMatch` is still current.
  case notModified
}

/// The token is sent on every request, so a redirect must never be followed to another origin.
private nonisolated final class RedirectRefusal: NSObject, URLSessionTaskDelegate, Sendable {
  static let shared = RedirectRefusal()

  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}

private nonisolated final class DownloadDelegate: NSObject, URLSessionTaskDelegate, Sendable {
  private let progress: (@Sendable (Double) -> Void)?
  private let observation = Mutex<NSKeyValueObservation?>(nil)
  private let task = Mutex<URLSessionTask?>(nil)

  init(progress: (@Sendable (Double) -> Void)?) {
    self.progress = progress
  }

  /// Whether a 200 had begun, so a failure since then cut a file off part-way.
  var fileStarted: Bool {
    task.withLock { ($0?.response as? HTTPURLResponse)?.statusCode == 200 }
  }

  /// Only a 200's body is the file; an error or a video's "preparing" answer is not progress.
  func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
    self.task.withLock { $0 = task }
    guard let progress else { return }
    let observer = task.progress.observe(\.fractionCompleted, options: [.new]) { [weak task] taskProgress, _ in
      guard (task?.response as? HTTPURLResponse)?.statusCode == 200 else { return }
      progress(min(max(taskProgress.fractionCompleted, 0), 1))
    }
    observation.withLock { $0 = observer }
  }

  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }

  func finish() {
    observation.withLock {
      $0?.invalidate()
      $0 = nil
    }
    task.withLock { $0 = nil }
  }
}
