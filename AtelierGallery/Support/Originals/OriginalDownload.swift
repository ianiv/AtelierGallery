import Foundation
import Observation

/// How one image's original is coming along, for the UI. `OriginalStore` updates it.
@Observable
final class OriginalDownload {
  enum State: Equatable {
    case idle
    case downloading
    /// The Mac was busy; the store asks again after `delay`. `attempt` counts retries from 1.
    case waitingToRetry(attempt: Int, delay: Duration)
    case ready(OriginalFile)
    case failed(GalleryError)
  }

  fileprivate(set) var state: State = .idle
  /// 0...1 while downloading; 1 once ready.
  fileprivate(set) var fraction: Double = 0
  /// When the store asks again, while `state` is `.waitingToRetry`.
  fileprivate(set) var retryDate: Date?
  @ObservationIgnored fileprivate var flight: UUID?

  var isActive: Bool {
    switch state {
    case .downloading, .waitingToRetry: true
    case .idle, .ready, .failed: false
    }
  }

  var isWaitingToRetry: Bool {
    if case .waitingToRetry = state { true } else { false }
  }

  var file: OriginalFile? {
    if case .ready(let file) = state { file } else { nil }
  }

  var error: GalleryError? {
    if case .failed(let error) = state { error } else { nil }
  }

  func dismissError() {
    if case .failed = state { state = .idle }
  }
}

/// One `OriginalDownload` per image, created on first use. Updates carry the id of the store's download that sent
/// them, so a late update from a cancelled download can't overwrite a newer one's state.
final class OriginalDownloads {
  private var items: [OriginalKey: OriginalDownload] = [:]

  nonisolated init() {}

  func download(for key: OriginalKey) -> OriginalDownload {
    if let existing = items[key] { return existing }
    let download = OriginalDownload()
    items[key] = download
    return download
  }

  func download(for image: ImageID, in project: ProjectID) -> OriginalDownload {
    download(for: OriginalKey(project: project, image: image))
  }

  /// Runs on the download's own task, which `OriginalStore` cancels before it can start another download of the same
  /// image, so a cancelled one arriving late must not take the state back from the newer one.
  func begin(_ key: OriginalKey, flight: UUID) {
    guard !Task.isCancelled else { return }
    let download = download(for: key)
    download.flight = flight
    download.fraction = 0
    download.retryDate = nil
    download.state = .downloading
  }

  func progress(_ key: OriginalKey, flight: UUID, fraction: Double) {
    let download = download(for: key)
    guard download.flight == flight, download.state == .downloading else { return }
    download.fraction = max(download.fraction, min(max(fraction, 0), 1))
  }

  func waitToRetry(_ key: OriginalKey, flight: UUID, attempt: Int, delay: Duration) {
    let download = download(for: key)
    guard download.flight == flight else { return }
    download.fraction = 0
    download.retryDate = .now + TimeInterval(delay.components.seconds) + Double(delay.components.attoseconds) / 1e18
    download.state = .waitingToRetry(attempt: attempt, delay: delay)
  }

  /// Records how a download ended: a file, an error, or `nil` when it was cancelled. A `nil` flight is a cache hit,
  /// which leaves a download that has since started alone.
  func finish(_ key: OriginalKey, flight: UUID?, with result: Result<OriginalFile, GalleryError>?) {
    let download = download(for: key)
    guard download.flight == flight else { return }
    download.flight = nil
    switch result {
    case .success(let file):
      download.fraction = 1
      download.state = .ready(file)
    case .failure(let error):
      download.fraction = 0
      download.state = .failed(error)
    case nil:
      download.fraction = 0
      download.state = .idle
    }
  }
}
