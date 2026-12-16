import SwiftUI

struct ConnectView: View {
  enum Mode {
    case initial
    case repair
  }

  let mode: Mode

  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var scenePhase
  @State private var model = ConnectModel()
  @State private var isScanning = false
  @FocusState private var focusedField: Field?

  private enum Field {
    case host
    case token
  }

  var body: some View {
    ScrollView {
      VStack(spacing: 28) {
        header
        scanSection
        manualSection
        status
        tips
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 24)
      .frame(maxWidth: 560)
      .frame(maxWidth: .infinity)
    }
    .scrollDismissesKeyboard(.interactively)
    .navigationTitle(mode == .repair ? "Re-pair" : "")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if mode == .repair, app.isShowingConnect {
        ToolbarItem(placement: .cancellationAction) {
          Button(role: .cancel) { dismiss() }
        }
      }
    }
    .sheet(isPresented: $isScanning) {
      QRScannerSheet { url in
        isScanning = false
        model.submitScanned(url)
      }
    }
    .task(id: model.request) {
      guard let request = model.request else { return }
      focusedField = nil
      await model.run(request, adopt: app.adopt(_:info:))
    }
  }

  private var header: some View {
    VStack(spacing: 12) {
      Image(systemName: "photo.stack")
        .font(.system(size: 44, weight: .medium))
        .foregroundStyle(.white)
        .frame(width: 88, height: 88)
        .background(
          LinearGradient(colors: [.accentColor, .accentColor.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing),
          in: .rect(cornerRadius: 22)
        )
        .accessibilityHidden(true)
      Text(mode == .repair ? "Pair Again" : "Connect to Atelier")
        .font(.largeTitle.bold())
        .multilineTextAlignment(.center)
      Text(headerMessage)
        .font(.body)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
    }
  }

  /// The token is legible only while it is being edited, so neither the app switcher's snapshot nor a token filled
  /// in from a scanned code shows it.
  private var showsToken: Bool {
    model.token.isEmpty || (scenePhase == .active && focusedField == .token)
  }

  private var headerMessage: String {
    if mode == .repair, let server = app.connection.server {
      return "Pairing replaces \(server.name). Scan the code Atelier shows, or enter its address and token."
    }
    return "Browse your Atelier projects on this device over Tailscale."
  }

  private var scanSection: some View {
    VStack(spacing: 10) {
      Button {
        isScanning = true
      } label: {
        Label("Scan Pairing Code", systemImage: "qrcode.viewfinder")
          .frame(maxWidth: .infinity)
      }
      .buttonStyle(.glassProminent)
      .controlSize(.large)
      .disabled(model.isVerifying)
      .accessibilityIdentifier("connect.scan")
      Text("On your Mac, open Atelier's Settings > Agents > Gallery app to show the code.")
        .font(.footnote)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
    }
  }

  private var manualSection: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Or enter the details")
        .font(.headline)
      VStack(spacing: 0) {
        TextField("Mac address, like my-mac.tailnet.ts.net", text: $model.host)
          .keyboardType(.URL)
          .textContentType(.URL)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .submitLabel(.next)
          .focused($focusedField, equals: .host)
          .onSubmit { focusedField = .token }
          .padding(14)
          .accessibilityIdentifier("connect.host")
        Divider()
          .padding(.leading, 14)
        // Not a SecureField: iOS would offer to save the token as a password, and a secure field shows nothing to
        // correct once the Mac has rejected a token.
        TextField("Gallery token", text: $model.token)
          .font(.body.monospaced())
          .foregroundStyle(showsToken ? AnyShapeStyle(.primary) : AnyShapeStyle(.clear))
          .overlay(alignment: .leading) {
            // A redacted field stops taking focus, so the redaction is a copy laid over the field's hidden text.
            if !showsToken {
              Text(model.token)
                .font(.body.monospaced())
                .lineLimit(1)
                .privacySensitive()
                .redacted(reason: .privacy)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
          }
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .submitLabel(.go)
          .focused($focusedField, equals: .token)
          .onSubmit { if model.canSubmit { model.submitManualEntry() } }
          .padding(14)
          .accessibilityValue(showsToken ? model.token : "Hidden")
          .accessibilityIdentifier("connect.token")
      }
      .background(.fill.tertiary, in: .rect(cornerRadius: 16))
      .disabled(model.isVerifying)
      Button {
        model.submitManualEntry()
      } label: {
        Text("Connect")
          .frame(maxWidth: .infinity)
      }
      .buttonStyle(.glass)
      .controlSize(.large)
      .disabled(!model.canSubmit)
      .accessibilityIdentifier("connect.submit")
    }
  }

  @ViewBuilder
  private var status: some View {
    switch model.state {
    case .idle:
      EmptyView()
    case .verifying(let host):
      HStack(spacing: 10) {
        ProgressView()
        Text("Connecting to \(host)…")
          .foregroundStyle(.secondary)
      }
      .accessibilityIdentifier("connect.verifying")
    case .failed(let failure):
      ErrorCard(title: failure.title, message: failure.message, recovery: failure.recovery, symbolName: failure.symbolName)
    }
  }

  private var tips: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Before you connect")
        .font(.subheadline.weight(.semibold))
      Label("Turn on Tailscale on this device and your Mac, signed in to the same tailnet.", systemImage: "network")
      Label("In Atelier, turn on Settings > Agents > Gallery app.", systemImage: "switch.2")
      Label("Your tailnet needs MagicDNS and HTTPS certificates turned on.", systemImage: "lock")
    }
    .font(.footnote)
    .foregroundStyle(.secondary)
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}
