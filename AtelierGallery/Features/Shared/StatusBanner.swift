import SwiftUI

/// A floating glass banner for a connection problem while content is still on screen.
struct StatusBanner: View {
  let error: GalleryError
  var isRetrying = false
  let retry: () -> Void

  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: error.symbolName)
        .font(.title3)
        .foregroundStyle(.orange)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(error.title)
          .font(.subheadline.weight(.semibold))
        Text(error.recovery)
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(3)
      }
      Spacer(minLength: 0)
      if isRetrying {
        ProgressView()
      } else {
        Button("Retry", action: retry)
          .font(.subheadline.weight(.semibold))
          .buttonStyle(.borderless)
          .accessibilityIdentifier("banner.retry")
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .glassEffect(.regular, in: .rect(cornerRadius: 22))
    .padding(.horizontal, 16)
    .padding(.bottom, 8)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("banner.status")
  }
}

/// An inline explanation of why something failed and what to do about it.
struct ErrorCard: View {
  let title: String
  let message: String
  var recovery: String?
  var symbolName = "exclamationmark.triangle"

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      Image(systemName: symbolName)
        .font(.title3)
        .foregroundStyle(.orange)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 4) {
        Text(title)
          .font(.headline)
        Text(message)
          .font(.subheadline)
        if let recovery {
          Text(recovery)
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
      }
      .fixedSize(horizontal: false, vertical: true)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(16)
    .background(.orange.opacity(0.12), in: .rect(cornerRadius: 18))
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("error.card")
  }
}

extension ErrorCard {
  init(_ error: GalleryError) {
    self.init(title: error.title, message: error.explanation, recovery: error.recovery, symbolName: error.symbolName)
  }
}
