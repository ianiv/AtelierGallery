import SwiftUI

/// The bottom sheet shown while a share gets its original ready: progress, a countdown while the Mac is busy, or what
/// went wrong, with Cancel always available.
struct ShareProgressView: View {
  let share: ShareModel

  @State private var height: CGFloat = 220

  var body: some View {
    VStack(spacing: 20) {
      status
      buttons
    }
    .padding(.horizontal, 24)
    .padding(.top, 28)
    .padding(.bottom, 12)
    .fixedSize(horizontal: false, vertical: true)
    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height = $0 }
    .frame(maxHeight: .infinity, alignment: .top)
    .presentationDetents([.height(height)])
    .presentationSizing(.form.fitted(horizontal: false, vertical: true))
    .presentationDragIndicator(.hidden)
    .interactiveDismissDisabled()
    .animation(.smooth, value: share.phase)
    .onChange(of: share.phase) { _, phase in
      guard case .working(_, .failed(let error)) = phase else { return }
      AccessibilityNotification.Announcement("\(error.title). \(error.recovery)").post()
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("share.progress")
  }

  private var isPoster: Bool { share.request.map { $0.image.isVideo && !$0.sharesVideo } ?? false }

  private var noun: String {
    if isPoster { return "Poster Frame" }
    return share.request?.sharesVideo == true ? "Video" : "Original"
  }

  @ViewBuilder
  private var status: some View {
    switch share.phase {
    case .working(let key, .fetching):
      if let request = share.request, let video = share.videoDownload(for: request) {
        RetryCountdownTimeline(isWaiting: video.isWaitingToRetry) { date in
          fetching(video, at: date)
        }
      } else {
        let download = share.downloads.download(for: key)
        RetryCountdownTimeline(isWaiting: download.isWaitingToRetry) { date in
          fetching(download, at: date)
        }
      }
    case .working(_, .preparing), .checking:
      StatusRow(symbol: nil, title: "Preparing…", status: "Removing metadata")
    case .idle:
      StatusRow(symbol: "xmark.circle", tint: .secondary, title: "Cancelled", status: "")
    case .working(_, .failed(let error)):
      StatusRow(
        symbol: error.symbolName,
        tint: .orange,
        title: error.title,
        status: "\(error.explanation) \(error.recovery)"
      )
    case .ready, .handingOff, .presenting:
      StatusRow(symbol: "checkmark.circle.fill", tint: .green, title: "Ready", status: "Opening the share sheet…")
    }
  }

  @ViewBuilder
  private func fetching(_ download: OriginalDownload, at date: Date) -> some View {
    if let retry = OriginalDownloadStatus.retryMessage(for: download, at: date) {
      StatusRow(symbol: "hourglass", title: "Mac Is Busy", status: retry, progress: retryProgress(download, at: date))
    } else if download.state == .downloading, download.fraction > 0 {
      StatusRow(
        symbol: "arrow.down.circle",
        title: "Getting \(noun)",
        status: "Downloading \(OriginalDownloadStatus.percent(download.fraction))",
        progress: download.fraction
      )
    } else {
      StatusRow(symbol: nil, title: "Getting \(noun)", status: OriginalDownloadStatus.preparingMessage(isPoster: isPoster))
    }
  }

  @ViewBuilder
  private func fetching(_ download: VideoDownload, at date: Date) -> some View {
    switch download.state {
    case .waitingToRetry(_, let delay):
      StatusRow(
        symbol: "hourglass",
        title: "Mac Is Busy",
        status: OriginalDownloadStatus.countdown(to: download.retryDate, at: date),
        progress: retryProgress(delay: delay, retryDate: download.retryDate, at: date)
      )
    case .downloading:
      StatusRow(
        symbol: "arrow.down.circle",
        title: "Getting \(noun)",
        status: VideoStatusText.downloading(download.fraction),
        progress: download.fraction
      )
    case .preparing(let progress):
      StatusRow(symbol: nil, title: "Getting \(noun)", status: VideoStatusText.preparing(progress), progress: progress)
    case .idle, .ready, .failed:
      StatusRow(symbol: nil, title: "Getting \(noun)", status: VideoStatusText.preparing(nil))
    }
  }

  /// How much of the wait before the next try has passed.
  private func retryProgress(_ download: OriginalDownload, at date: Date) -> Double? {
    guard case .waitingToRetry(_, let delay) = download.state else { return nil }
    return retryProgress(delay: delay, retryDate: download.retryDate, at: date)
  }

  private func retryProgress(delay: Duration, retryDate: Date?, at date: Date) -> Double? {
    guard let retryDate else { return nil }
    let total = Double(delay.components.seconds) + Double(delay.components.attoseconds) / 1e18
    guard total > 0 else { return nil }
    return min(max(1 - retryDate.timeIntervalSince(date) / total, 0), 1)
  }

  private var buttons: some View {
    HStack(spacing: 12) {
      Button {
        share.cancel()
      } label: {
        Text("Cancel")
          .frame(maxWidth: .infinity)
      }
      .buttonStyle(.glass)
      .accessibilityIdentifier("share.cancel")
      if case .working(_, .failed) = share.phase {
        Button {
          share.retry()
        } label: {
          Text("Try Again")
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .accessibilityIdentifier("share.retry")
      }
    }
    .controlSize(.large)
    .disabled(!share.isShowingModal)
  }
}

/// A symbol, or a spinner when `symbol` is nil, beside a title and a status line, with an optional progress bar.
private struct StatusRow: View {
  let symbol: String?
  var tint: Color = .accentColor
  let title: String
  let status: String
  var progress: Double?

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .firstTextBaseline, spacing: 14) {
        Group {
          if let symbol {
            Image(systemName: symbol)
              .foregroundStyle(tint)
              .contentTransition(.symbolEffect(.replace))
          } else {
            ProgressView()
          }
        }
        .font(.title2)
        .frame(width: 32)
        .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 4) {
          Text(title)
            .font(.headline)
            .accessibilityIdentifier("share.title")
          Text(status)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.updatesFrequently)
            .accessibilityIdentifier("share.status")
        }
        Spacer(minLength: 0)
      }
      if let progress {
        ProgressView(value: progress)
          .progressViewStyle(.linear)
          .accessibilityLabel(title)
      }
    }
  }
}
