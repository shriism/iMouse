import AVFoundation
import MouseCore
import SwiftUI
import VisionKit

struct PairingView: View {
    let link: MacLink
    @State private var isScanning = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Spacer()
            Image(systemName: "computermouse.fill")
                .font(.system(size: 32, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 72, height: 72)
                .background(.indigo.gradient, in: .rect(cornerRadius: 20))
                .accessibilityHidden(true)
            Text("Scan the code\non your Mac").font(.largeTitle.bold())
            Spacer()
            if let error { Text(error).font(.callout).foregroundStyle(.red) }
            VStack(spacing: 12) {
                if DataScannerViewController.isSupported {
                    Button { startScanning() } label: {
                        Text("Scan").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent)
                }
                PasteButton(payloadType: String.self) { strings in
                    Task { @MainActor in use(strings.first ?? "") }
                }
                .buttonBorderShape(.capsule)
                .frame(maxWidth: .infinity)
            }
        }
        .padding(24)
        .sheet(isPresented: $isScanning) {
            CodeScanner { code in
                guard use(code) else { return }
                isScanning = false
            }
            .ignoresSafeArea()
        }
    }

    private func startScanning() {
        Task {
            if await AVCaptureDevice.requestAccess(for: .video) { error = nil; isScanning = true } else {
                error = "Allow Camera in Settings, or paste the code."
            }
        }
    }

    @discardableResult
    private func use(_ code: String) -> Bool {
        guard let pairing = Pairing(code: code) else {
            error = "Wrong code"
            return false
        }
        link.pair(pairing)
        return true
    }
}

private struct CodeScanner: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCode) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }
    func updateUIViewController(_: DataScannerViewController, context: Context) {}
    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) { scanner.stopScanning() }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (String) -> Void
        init(_ onCode: @escaping (String) -> Void) { self.onCode = onCode }
        func dataScanner(_: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for case let .barcode(barcode) in items { if let code = barcode.payloadStringValue { onCode(code) } }
        }
    }
}
