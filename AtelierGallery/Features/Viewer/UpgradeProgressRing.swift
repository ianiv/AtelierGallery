import SwiftUI

/// A small ring showing how far the original has loaded, on its own glass circle unless `isBare`.
struct UpgradeProgressRing: View {
  let progress: Double
  var isBare = false

  @ScaledMetric(relativeTo: .body) private var side: CGFloat = 22

  var body: some View {
    if isBare {
      ring
    } else {
      ring
        .padding(8)
        .glassEffect(.regular, in: .circle)
        .accessibilityElement()
        .accessibilityLabel("Loading original")
        .accessibilityValue(progress.formatted(.percent.precision(.fractionLength(0))))
        .accessibilityIdentifier("viewer.upgradeProgress")
    }
  }

  private var ring: some View {
    ZStack {
      Circle()
        .stroke(.secondary.opacity(0.35), lineWidth: 3)
      Circle()
        .trim(from: 0, to: min(max(progress, 0.02), 1))
        .stroke(.tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
        .rotationEffect(.degrees(-90))
        .animation(.linear(duration: 0.2), value: progress)
    }
    .frame(width: side, height: side)
  }
}
