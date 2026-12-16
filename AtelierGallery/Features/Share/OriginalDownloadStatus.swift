import SwiftUI

/// A glass capsule showing an original on its way: the download's progress, or a wait while the Mac is busy.
struct OriginalDownloadStatus: View {
  let download: OriginalDownload
  let isPoster: Bool

  var body: some View {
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
    .accessibilityIdentifier("viewer.originalStatus")
  }

  private var message: String {
    let subject = isPoster ? "poster frame" : "original"
    switch download.state {
    case .waitingToRetry(let attempt, let delay):
      let seconds = max(Int((Double(delay.components.attoseconds) / 1e18 + Double(delay.components.seconds)).rounded(.up)), 1)
      return "Mac is busy. Trying again in \(seconds) s (\(attempt) of \(OriginalStore.maxRetries))"
    case .downloading where download.fraction > 0:
      return "Getting \(subject)… \(download.fraction.formatted(.percent.precision(.fractionLength(0))))"
    default:
      return "Mac is preparing the \(subject)…"
    }
  }
}
