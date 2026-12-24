import Foundation

extension BatchShareModel {
  enum ItemState: Equatable {
    case waiting
    case fetching
    /// Removing metadata from the fetched file.
    case preparing
    case done(OriginalFile, bytes: Int64)
    case failed(GalleryError)

    var file: OriginalFile? {
      if case .done(let file, _) = self { file } else { nil }
    }

    var error: GalleryError? {
      if case .failed(let error) = self { error } else { nil }
    }
  }

  struct Failure: Equatable {
    let error: GalleryError
    /// How many items aren't ready.
    let missing: Int
    let total: Int
    /// The error stops every item, such as a refused token, rather than failing one.
    let stopsBatch: Bool
  }

  enum Phase: Equatable {
    case idle
    /// Looking for the files on disk. Nothing is shown yet, so cached files don't flash the modal.
    case checking
    case working
    case failed(Failure)
    /// Done while the app was in the background; hands off when it is active again.
    case ready([ShareItem])
    /// Waiting for the modal to go before presenting the share sheet.
    case handingOff([ShareItem])
    case presenting([ShareItem])
  }

  enum Outcome: Sendable {
    case done(OriginalFile)
    case fetchFailed(GalleryError)
    case prepareFailed(GalleryError)
    case cutOff
  }

  enum Step {
    case next
    /// Fetch the item again, later, with originals one at a time.
    case requeue
    /// Stop every other item too.
    case stop
  }

  /// Errors that would fail every other item too, so the batch stops at the first.
  static func stopsBatch(_ error: GalleryError) -> Bool {
    if error.isConnectivityProblem || error.isProjectGone { return true }
    switch error {
    case .unauthorized, .forbidden, .galleryDisabled, .storageFailure, .incompatibleAPI: return true
    default: return false
    }
  }

  /// Which originals may start: at most `limit` at once. An item still busy after its store's own retries goes to
  /// the back once, and originals are then fetched one at a time.
  struct Schedule {
    private var queue: [Int]
    private var limit: Int
    private var running = 0
    private(set) var requeued: Set<Int> = []

    init(originals: [Int], limit: Int) {
      queue = originals
      self.limit = limit
    }

    /// The originals to start now, counted as running.
    mutating func startable() -> [Int] {
      var started: [Int] = []
      while running < limit, !queue.isEmpty {
        started.append(queue.removeFirst())
        running += 1
      }
      return started
    }

    mutating func finished() {
      running -= 1
    }

    /// Queues a busy item again. Returns true for a video, which starts again at once.
    mutating func requeue(_ index: Int, isVideo: Bool) -> Bool {
      requeued.insert(index)
      limit = 1
      if !isVideo { queue.append(index) }
      return isVideo
    }

    mutating func stop() {
      queue.removeAll()
    }
  }
}

extension ShareFileSource {
  /// Fetches the request's file and prepares it for sharing, calling `preparing` before it strips metadata.
  func outcome(for request: ShareModel.Request, preparing: @MainActor () -> Void) async -> BatchShareModel.Outcome {
    let file: OriginalFile
    do {
      file = try await fetch(request)
    } catch is CancellationError {
      return .cutOff
    } catch {
      return .fetchFailed(error as? GalleryError ?? .invalidResponse(error.localizedDescription))
    }
    guard !Task.isCancelled else { return .cutOff }
    guard request.removesMetadata else { return .done(file) }
    preparing()
    do {
      return .done(try await prepare(file, for: request))
    } catch is CancellationError {
      return .cutOff
    } catch {
      return .prepareFailed(error as? GalleryError ?? .storageFailure(error.localizedDescription))
    }
  }
}
