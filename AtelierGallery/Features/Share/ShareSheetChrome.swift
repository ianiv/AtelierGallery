import SwiftUI

/// The share progress sheet's frame: a bottom sheet exactly as tall as its content, which only its buttons close.
struct ShareSheetChrome: ViewModifier {
  @State private var height: CGFloat = 220

  func body(content: Content) -> some View {
    content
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
  }
}

/// A symbol, or a spinner when `symbol` is nil, beside a title and a status line, with an optional progress bar.
struct StatusRow: View {
  let symbol: String?
  var tint: Color = .accentColor
  let title: String
  let status: String
  var detail: String?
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
          if let detail {
            Text(detail)
              .font(.subheadline)
              .foregroundStyle(.secondary)
              .monospacedDigit()
              .fixedSize(horizontal: false, vertical: true)
              .accessibilityAddTraits(.updatesFrequently)
              .accessibilityIdentifier("share.detail")
          }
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
