import AVFoundation
import SwiftUI
import VisionKit

/// Scans an `ateliergallery://` pairing code, with guidance where scanning isn't possible.
struct QRScannerSheet: View {
  let onScan: (URL) -> Void

  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL
  @State private var availability = Availability.checking

  enum Availability {
    case checking
    case ready
    case unsupported
    case denied
  }

  var body: some View {
    NavigationStack {
      content
        .navigationTitle("Scan Pairing Code")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button(role: .cancel) { dismiss() }
          }
        }
    }
    .task { availability = await Self.availability() }
  }

  @ViewBuilder
  private var content: some View {
    switch availability {
    case .checking:
      ProgressView()
    case .ready:
      DataScannerRepresentable(onScan: onScan)
        .ignoresSafeArea(edges: .bottom)
        .overlay(alignment: .bottom) {
          Text("Point at the code in Atelier's Gallery app settings.")
            .font(.callout)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .glassEffect(.regular, in: .capsule)
            .padding(.bottom, 32)
        }
    case .unsupported:
      ContentUnavailableView {
        Label("Scanning Unavailable", systemImage: "qrcode.viewfinder")
      } description: {
        Text(
          "This device can't scan codes. Enter your Mac's address and token instead, or open the pairing link on this device."
        )
      } actions: {
        Button("Enter Manually") { dismiss() }
          .buttonStyle(.glassProminent)
      }
    case .denied:
      ContentUnavailableView {
        Label("Camera Access Off", systemImage: "camera")
      } description: {
        Text("Allow camera access in Settings to scan the pairing code, or enter the address and token instead.")
      } actions: {
        Button("Open Settings") {
          if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        }
        .buttonStyle(.glassProminent)
        Button("Enter Manually") { dismiss() }
      }
    }
  }

  private static func availability() async -> Availability {
    guard DataScannerViewController.isSupported else { return .unsupported }
    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .notDetermined:
      guard await AVCaptureDevice.requestAccess(for: .video) else { return .denied }
    case .denied, .restricted:
      return .denied
    default:
      break
    }
    return DataScannerViewController.isAvailable ? .ready : .denied
  }
}

private struct DataScannerRepresentable: UIViewControllerRepresentable {
  let onScan: (URL) -> Void

  func makeUIViewController(context: Context) -> DataScannerViewController {
    let scanner = DataScannerViewController(
      recognizedDataTypes: [.barcode(symbologies: [.qr])],
      qualityLevel: .balanced,
      isHighlightingEnabled: true
    )
    scanner.delegate = context.coordinator
    return scanner
  }

  func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
    context.coordinator.onScan = onScan
    if !scanner.isScanning { try? scanner.startScanning() }
  }

  static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
    scanner.stopScanning()
  }

  func makeCoordinator() -> Coordinator {
    Coordinator(onScan: onScan)
  }

  final class Coordinator: NSObject, DataScannerViewControllerDelegate {
    var onScan: (URL) -> Void
    private var hasScanned = false

    init(onScan: @escaping (URL) -> Void) {
      self.onScan = onScan
    }

    /// Other QR codes are ignored, so the scanner keeps looking until it sees a pairing code.
    func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
      guard !hasScanned else { return }
      for item in addedItems {
        guard case .barcode(let barcode) = item, let payload = barcode.payloadStringValue,
          let url = URL(string: payload), url.scheme?.lowercased() == PairingLink.scheme
        else { continue }
        hasScanned = true
        dataScanner.stopScanning()
        onScan(url)
        return
      }
    }
  }
}
