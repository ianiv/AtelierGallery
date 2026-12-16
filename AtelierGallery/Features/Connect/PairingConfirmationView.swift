import SwiftUI

/// Asks before saving a pairing that arrived as a link: the link carries a token, and anyone can send one.
struct PairingConfirmationView: View {
  let link: PairingLink

  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var model = ConnectModel()

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(spacing: 20) {
          Image(systemName: "desktopcomputer")
            .font(.system(size: 48))
            .foregroundStyle(.tint)
            .accessibilityHidden(true)
          Text("Connect to \(link.name)?")
            .font(.title2.bold())
            .multilineTextAlignment(.center)
          Text(link.baseURL.host() ?? link.baseURL.absoluteString)
            .font(.callout.monospaced())
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
          Text(explanation)
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
          status
        }
        .padding(24)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
      }
      .safeAreaInset(edge: .bottom) {
        Button {
          model.request = ConnectRequest(link: link)
        } label: {
          Text("Connect")
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        .disabled(model.isVerifying)
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
        .accessibilityIdentifier("pairing.confirm")
      }
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(role: .cancel) { dismiss() }
        }
      }
      .task(id: model.request) {
        guard let request = model.request else { return }
        await model.run(request, adopt: app.adopt(_:info:))
      }
    }
    .presentationDetents([.medium, .large])
  }

  private var explanation: String {
    var text = "This link includes an access token for Atelier's gallery. Connect only if it came from your own Mac."
    if let current = app.connection.server, current.baseURL != link.baseURL {
      text += " It replaces \(current.name)."
    }
    return text
  }

  @ViewBuilder
  private var status: some View {
    switch model.state {
    case .idle:
      EmptyView()
    case .verifying:
      HStack(spacing: 10) {
        ProgressView()
        Text("Connecting…")
          .foregroundStyle(.secondary)
      }
    case .failed(let failure):
      ErrorCard(title: failure.title, message: failure.message, recovery: failure.recovery, symbolName: failure.symbolName)
    }
  }
}
