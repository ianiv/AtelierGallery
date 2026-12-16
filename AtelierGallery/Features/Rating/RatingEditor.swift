import Foundation
import Observation

/// Sets star ratings on the Mac for one project's images.
///
/// A change shows in the grid at once. It is sent once the image's rating has stayed put for `debounce`, with at most
/// one request per image in flight; a change made meanwhile is sent after it. A busy Mac gets the change once more
/// after a short wait, and a change cut off by leaving the app is sent again once the app is back. If the Mac
/// refuses, the image goes back to the last rating the Mac confirmed.
///
/// `GridModels` keeps an editor for as long as the project is open or a change in it is unsaved, so a grid that is
/// opened again sees the changes still on their way, but not the banner of a failure it didn't show.
@Observable
final class RatingEditor {
  typealias Writer = @Sendable (_ image: ImageID, _ rating: Int) async throws -> GalleryImage
  typealias BackgroundRunner =
    @MainActor (String, @escaping @Sendable () async throws -> GalleryImage) async throws -> GalleryImage

  struct Failure: Equatable {
    let image: ImageID
    /// The rating that wasn't saved, which Retry sends again.
    let attempted: Int
    let error: GalleryError
  }

  static let debounce: Duration = .milliseconds(300)
  /// The longest a change waits to be sent again to a busy Mac, whatever its Retry-After says.
  static let longestBusyWait: Duration = .seconds(3)
  static let busyWaitWithoutRetryAfter: Duration = .seconds(1)
  static let readOnly: Writer = { _, _ in throw GalleryError.forbidden }

  private(set) var failure: Failure?
  /// Goes up by one on every failure, so a view can react to each of them.
  private(set) var failureCount = 0

  /// The grid model showing this project, set by it. A newer grid for the same project takes over.
  @ObservationIgnored weak var grid: GridModel?

  /// Whether the app is in the foreground. A change cut off in the background is sent again when this turns true.
  /// Each iPad window has its own editors, so with several windows a cut-off change is sent again when its own
  /// window becomes active.
  @ObservationIgnored var isSceneActive = true {
    didSet {
      if isSceneActive, !oldValue { resumeCutOffChanges() }
    }
  }

  /// Whether a change is waiting or on its way to the Mac.
  var hasUnsavedChanges: Bool { !edits.isEmpty }

  /// Called whenever the last unsaved change is settled, saved or not.
  @ObservationIgnored var onSettled: (() -> Void)?

  private struct Edit {
    /// What the Mac last said the rating is.
    var confirmed: Int
    var desired: Int
    var debounce: Task<Void, Never>?
    var isSending = false
    var wasResentAfterBusy = false
    var wasResumedAfterCutOff = false
    var resumesOnActive = false
  }

  @ObservationIgnored private var edits: [ImageID: Edit] = [:] {
    didSet {
      if edits.isEmpty { onSettled?() }
    }
  }
  @ObservationIgnored private let write: Writer
  @ObservationIgnored private let runInBackground: BackgroundRunner
  @ObservationIgnored private let clock: any Clock<Duration>
  @ObservationIgnored private let debounce: Duration

  init(
    write: @escaping Writer,
    debounce: Duration = RatingEditor.debounce,
    clock: any Clock<Duration> = ContinuousClock(),
    runInBackground: @escaping BackgroundRunner = { try await BackgroundExecution.run(named: $0, operation: $1) }
  ) {
    self.write = write
    self.debounce = debounce
    self.clock = clock
    self.runInBackground = runInBackground
  }

  /// The rating not yet confirmed by the Mac, which a freshly loaded page must not overwrite.
  func pendingRating(for image: ImageID) -> Int? {
    edits[image]?.desired
  }

  /// Shows `rating` (0 clears) at once and saves it on the Mac shortly after.
  func set(_ rating: Int, for image: ImageID) {
    guard let grid, let current = grid.image(withID: image) else { return }
    let rating = min(max(rating, 0), 5)
    var edit = edits[image] ?? Edit(confirmed: current.rating, desired: current.rating)
    edit.desired = rating
    edit.wasResentAfterBusy = false
    edit.wasResumedAfterCutOff = false
    edit.resumesOnActive = false
    edit.debounce?.cancel()
    edit.debounce = scheduleSend(of: image)
    edits[image] = edit
    grid.setLocalRating(rating, for: image)
    if failure != nil { failure = nil }
  }

  /// Sends the rating that failed again, or only hides the failure when the grid no longer has its image.
  func retry() {
    guard let failure else { return }
    guard grid?.image(withID: failure.image) != nil else {
      self.failure = nil
      return
    }
    set(failure.attempted, for: failure.image)
  }

  func dismissFailure() {
    if failure != nil { failure = nil }
  }

  // MARK: - Private

  private func scheduleSend(of image: ImageID, after delay: Duration? = nil) -> Task<Void, Never> {
    let clock = clock
    let delay = delay ?? debounce
    return Task {
      do {
        try await clock.sleep(for: delay)
      } catch {
        return
      }
      // A newer change cancels this task, possibly after its sleep has already ended.
      guard !Task.isCancelled, var edit = edits[image] else { return }
      edit.debounce = nil
      edits[image] = edit
      send(image)
    }
  }

  private func send(_ image: ImageID) {
    guard var edit = edits[image], edit.debounce == nil, !edit.isSending else { return }
    guard edit.desired != edit.confirmed else {
      edits[image] = nil
      return
    }
    edit.isSending = true
    edits[image] = edit
    let rating = edit.desired
    let write = write
    let runInBackground = runInBackground
    Task {
      let result: Result<GalleryImage, any Error>
      do {
        result = .success(try await runInBackground("Set rating") { try await write(image, rating) })
      } catch {
        result = .failure(error)
      }
      finish(image, result: result)
    }
  }

  private func finish(_ image: ImageID, result: Result<GalleryImage, any Error>) {
    guard var edit = edits[image] else { return }
    edit.isSending = false
    switch result {
    case .success(let saved):
      edit.confirmed = saved.rating
      if failure != nil { failure = nil }
      if edit.desired == saved.rating, edit.debounce == nil {
        edits[image] = nil
        grid?.replace(saved)
      } else {
        edits[image] = edit
        send(image)
      }
    case .failure(let error as GalleryError) where !edit.wasResentAfterBusy && Self.busyWait(for: error) != nil:
      if edit.debounce == nil {
        edit.wasResentAfterBusy = true
        edit.debounce = scheduleSend(of: image, after: Self.busyWait(for: error))
      }
      edits[image] = edit
    case .failure(is CancellationError) where !edit.wasResumedAfterCutOff:
      // Nothing here cancels a write, so this is the system ending the app's background time. A newer change
      // waiting for its debounce is sent anyway.
      if edit.debounce == nil {
        edit.wasResumedAfterCutOff = true
        edit.resumesOnActive = !isSceneActive
      }
      edits[image] = edit
      if isSceneActive { send(image) }
    case .failure(is CancellationError):
      rollBack(image, to: edit)
    case .failure(let error):
      rollBack(image, to: edit)
      let error = error as? GalleryError ?? .unreachable(.networkConnectionLost)
      if error.isProjectGone {
        grid?.noteProjectGone()
        return
      }
      failure = Failure(image: image, attempted: edit.desired, error: error)
      failureCount += 1
    }
  }

  private func rollBack(_ image: ImageID, to edit: Edit) {
    edit.debounce?.cancel()
    edits[image] = nil
    grid?.setLocalRating(edit.confirmed, for: image)
  }

  private func resumeCutOffChanges() {
    for (image, edit) in edits where edit.resumesOnActive {
      edits[image]?.resumesOnActive = false
      send(image)
    }
  }

  /// How long to wait before sending again, or nil when `error` isn't the Mac being busy.
  private static func busyWait(for error: GalleryError) -> Duration? {
    guard case .busy(let retryAfter) = error else { return nil }
    return min(max(retryAfter ?? busyWaitWithoutRetryAfter, .zero), longestBusyWait)
  }
}

extension RatingEditor {
  /// What tapping star `tapped` on an image rated `current` sets: tapping the current rating clears it, as on the Mac.
  nonisolated static func next(current: Int, tapped: Int) -> Int {
    tapped == current ? 0 : tapped
  }
}
