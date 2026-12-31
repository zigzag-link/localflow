import AVFoundation
import LocalFlowCore
import SwiftUI
import VisionKit

/// Asks for the camera when it opens, and only then.
struct QRScannerView: View {
    /// The address can be entered where this was opened.
    var mayType = true
    var found: (QRLink) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var isAllowed: Bool?

    var body: some View {
        NavigationStack {
            Group {
                if isAllowed == true, DataScannerViewController.isSupported {
                    Scanner(found: found).ignoresSafeArea(edges: .bottom)
                } else if isAllowed == false {
                    ContentUnavailableView {
                        Label("The camera is off for LocalFlow", systemImage: "camera")
                    } description: {
                        Text(mayType ? "Turn it on in Settings, or enter the address instead." : "Turn it on in Settings.")
                    } actions: {
                        Button("Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                    }
                } else if isAllowed == true {
                    ContentUnavailableView("This iPhone cannot scan here", systemImage: "qrcode",
                                           description: mayType ? Text("Enter the address instead.") : nil)
                }
            }
            .navigationTitle("Scan the QR code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .task { isAllowed = await AVCaptureDevice.requestAccess(for: .video) }
    }
}

private struct Scanner: UIViewControllerRepresentable {
    var found: (QRLink) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(found: found) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        if !scanner.isScanning { try? scanner.startScanning() }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private var found: ((QRLink) -> Void)?

        init(found: @escaping (QRLink) -> Void) { self.found = found }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let code) in items {
                guard let link = code.payloadStringValue.flatMap(QRLink.init) else { continue }
                found?(link)
                found = nil // one scan, one answer
                return
            }
        }
    }
}
