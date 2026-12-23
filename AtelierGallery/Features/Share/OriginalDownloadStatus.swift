import SwiftUI

/// A glass capsule showing an original on its way: the download's progress, or a wait while the Mac is busy.
struct OriginalDownloadStatus: View {
  let download: OriginalDownload
  let isPoster: Bool

  var body: some View {
    RetryCountdownTimeline(isWaiting: download.isWaitingToRetry) { date in
      let message = message(at: date)
      HStack(spacing: 10) {
        UpgradeProgressRing(progress: download.fraction, isBare: true)
        Text(message)
          .font(.footnote.weight(.medium))
          .monospacedDigit()
      }
      .padding(.leading, 8)
      .padding(.trailing, 14)
      .padding(.vertical, 6)
      .glassEffect(.regular, in: .capsule)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(message)
      .accessibilityAddTraits(.updatesFrequently)
      .accessibilityIdentifier("viewer.originalStatus")
    }
  }

  private func message(at date: Date) -> String {
    if let retry = Self.retryMessage(for: download, at: date) { return "Mac is busy. \(retry)" }
    if download.state == .downloading, download.fraction > 0 {
      return "Getting \(Self.subject(isPoster: isPoster))… \(Self.percent(download.fraction))"
    }
    return Self.preparingMessage(isPoster: isPoster)
  }

  /// "Trying again in N s (k of 3)" while the store waits out a busy Mac, counting down to `retryDate`.
  static func retryMessage(for download: OriginalDownload, at date: Date) -> String? {
    guard case .waitingToRetry(let attempt, _) = download.state else { return nil }
    return retryMessage(attempt: attempt, retryDate: download.retryDate, at: date)
  }

  static func retryMessage(attempt: Int, retryDate: Date?, at date: Date) -> String {
    "\(countdown(to: retryDate, at: date)) (\(attempt) of \(OriginalStore.maxRetries))"
  }

  /// "Trying again in N s", counting down to `retryDate`.
  static func countdown(to retryDate: Date?, at date: Date) -> String {
    let remaining = (retryDate ?? date).timeIntervalSince(date)
    let seconds = max(Int(remaining.rounded(.up)), 1)
    return "Trying again in \(seconds) s"
  }

  static func preparingMessage(isPoster: Bool) -> String {
    "Mac is preparing the \(subject(isPoster: isPoster))…"
  }

  static func subject(isPoster: Bool) -> String {
    isPoster ? "poster frame" : "original"
  }

  static func percent(_ fraction: Double) -> String {
    fraction.formatted(.percent.precision(.fractionLength(0)))
  }
}

/// Redraws `content` every second while a download waits to retry, so its countdown stays current, and only when the
/// download changes otherwise.
struct RetryCountdownTimeline<Content: View>: View {
  let isWaiting: Bool
  @ViewBuilder let content: (Date) -> Content

  var body: some View {
    if isWaiting {
      TimelineView(.periodic(from: .now, by: 1)) { timeline in
        content(timeline.date)
      }
    } else {
      content(.now)
    }
  }
}
