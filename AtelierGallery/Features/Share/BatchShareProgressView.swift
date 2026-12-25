import SwiftUI

/// The bottom sheet shown while a batch share gets its files ready: one bar for the whole batch, what it waits on, or
/// why nothing can be shared, with Cancel always available.
struct BatchShareProgressView: View {
  let batch: BatchShareModel

  var body: some View {
    VStack(spacing: 20) {
      status
      buttons
    }
    .modifier(ShareSheetChrome())
    .onAppear { batch.modalDidAppear() }
    .animation(.smooth, value: batch.phase)
    .onChange(of: batch.phase) { _, phase in
      guard case .failed(let failure) = phase else { return }
      let (title, status) = Self.text(for: failure)
      AccessibilityNotification.Announcement("\(title). \(status)").post()
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("share.progress")
  }

  @ViewBuilder
  private var status: some View {
    switch batch.phase {
    case .working, .checking:
      RetryCountdownTimeline(isWaiting: batch.isWaitingToRetry) { date in
        StatusRow(
          symbol: nil,
          title: "Getting \(batch.noun)",
          status: Self.count(done: batch.doneCount, of: batch.requests.count, bytes: batch.doneBytes),
          detail: batch.activity(at: date),
          progress: batch.fraction
        )
      }
    case .failed(let failure):
      let (title, status) = Self.text(for: failure)
      StatusRow(symbol: failure.error.symbolName, tint: .orange, title: title, status: status)
    case .idle:
      StatusRow(symbol: "xmark.circle", tint: .secondary, title: "Cancelled", status: "")
    case .ready, .handingOff, .presenting:
      StatusRow(symbol: "checkmark.circle.fill", tint: .green, title: "Ready", status: "Opening the share sheet…")
    }
  }

  private var buttons: some View {
    HStack(spacing: 12) {
      Button {
        batch.cancel()
      } label: {
        Text("Cancel")
          .frame(maxWidth: .infinity)
      }
      .buttonStyle(.glass)
      .accessibilityIdentifier("share.cancel")
      if case .failed = batch.phase {
        Button {
          batch.retry()
        } label: {
          Text("Try Again")
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .accessibilityIdentifier("share.retry")
      }
    }
    .controlSize(.large)
    .disabled(!batch.isShowingModal)
  }

  /// "3 of 5 · 61 MB", counting the files that are ready.
  static func count(done: Int, of total: Int, bytes: Int64) -> String {
    let count = "\(done) of \(total)"
    guard bytes > 0 else { return count }
    return "\(count) · \(bytes.formatted(.byteCount(style: .file)))"
  }

  /// The failure's title and explanation: what one item's error says when only some are missing, so nothing is shared.
  static func text(for failure: BatchShareModel.Failure) -> (title: String, status: String) {
    let error = failure.error
    if failure.stopsBatch || failure.missing == failure.total {
      return (error.title, "\(error.explanation) \(error.recovery)")
    }
    return ("Couldn't Get \(failure.missing) of \(failure.total)", "\(error.explanation) Nothing was shared.")
  }
}
