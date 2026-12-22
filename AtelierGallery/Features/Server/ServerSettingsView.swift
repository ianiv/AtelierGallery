import SwiftUI

/// The paired Mac: what it is, whether it answers, and the way to pair again or disconnect.
struct ServerSettingsView: View {
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var isConfirmingDisconnect = false
  @AppStorage(ShareSettings.removesMetadataKey) private var removesMetadata = ShareSettings.removesMetadataDefault

  var body: some View {
    NavigationStack {
      List {
        if let server = app.connection.server {
          Section("Mac") {
            LabeledContent("Name", value: server.name)
            LabeledContent("Address") {
              Text(server.baseURL.host() ?? server.baseURL.absoluteString)
                .textSelection(.enabled)
            }
            LabeledContent("Atelier", value: app.serverInfo?.appVersion ?? server.lastAppVersion ?? "—")
            LabeledContent("Paired", value: server.addedAt.formatted(date: .abbreviated, time: .omitted))
            LabeledContent("Status") { statusLabel }
          }
          if let error = app.connectionError {
            Section {
              ErrorCard(error)
                .listRowInsets(EdgeInsets())
            }
          }
          Section {
            NavigationLink {
              ConnectView(mode: .repair)
            } label: {
              Label("Re-pair", systemImage: "qrcode.viewfinder")
            }
            .accessibilityIdentifier("server.repair")
          } footer: {
            Text("Pair again after resetting the gallery token in Atelier, or to switch to another Mac.")
          }
          Section {
            Toggle("Remove Metadata When Sharing", isOn: $removesMetadata)
              .accessibilityIdentifier("settings.removeMetadata")
          } header: {
            Text("Sharing")
          } footer: {
            Text(
              removesMetadata
                ? "To keep metadata for one image or video, touch and hold Share and choose the “with Metadata” option."
                : "To remove metadata for one image or video, touch and hold Share and choose the “without Metadata” option."
            )
          }
          Section {
            Button("Disconnect", systemImage: "xmark.circle", role: .destructive) {
              isConfirmingDisconnect = true
            }
            .accessibilityIdentifier("server.disconnect")
          } footer: {
            Text("Removes the token and the images cached from this Mac.")
          }
        }
      }
      .navigationTitle("Server")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button(role: .close) { dismiss() }
        }
      }
      .confirmationDialog(
        "Disconnect from \(app.connection.server?.name ?? "this Mac")?",
        isPresented: $isConfirmingDisconnect,
        titleVisibility: .visible
      ) {
        Button("Disconnect", role: .destructive) { app.disconnect() }
      } message: {
        Text("You'll need the pairing code from Atelier to connect again.")
      }
    }
  }

  /// Not a `Label`: as the value of a `LabeledContent` in a list row, a `Label` makes the row about 200 pt taller.
  @ViewBuilder
  private var statusLabel: some View {
    switch app.phase {
    case .connected:
      HStack(spacing: 6) {
        Image(systemName: "checkmark.circle.fill")
          .accessibilityHidden(true)
        Text("Connected")
      }
      .foregroundStyle(.green)
    case .verifying:
      HStack(spacing: 6) {
        ProgressView()
        Text("Checking…")
      }
    case .failed(let error):
      HStack(spacing: 6) {
        Image(systemName: error.symbolName)
          .accessibilityHidden(true)
        Text(error.title)
      }
      .foregroundStyle(.orange)
    case .unpaired:
      Text("Not paired")
    }
  }
}
