import SwiftUI

/// A brief glass message at the top of a screen that dismisses itself.
struct NoticeBanner: View {
  let message: String
  var duration: Duration = .seconds(5)
  let dismiss: () -> Void

  var body: some View {
    Label(message, systemImage: "info.circle")
      .font(.subheadline)
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
      .glassEffect(.regular, in: .rect(cornerRadius: 22))
      .padding(.horizontal, 16)
      .padding(.top, 8)
      .onTapGesture(perform: dismiss)
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(.isButton)
      .accessibilityHint("Dismisses this message.")
      .accessibilityAction { dismiss() }
      .accessibilityAction(.escape) { dismiss() }
      .task(id: message) {
        try? await Task.sleep(for: duration)
        if !Task.isCancelled { dismiss() }
      }
      .accessibilityIdentifier("banner.notice")
  }
}
