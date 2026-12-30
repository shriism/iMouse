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
            VStack(alignment: .leading, spacing: 8) {
                Text("Your iPhone is\nyour mouse").font(.largeTitle.bold())
                Text("Pair with your Mac once. After that, just open the app.")
                    .font(.body).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 14) {
                step("1", "Open iPhoneMouse on your Mac")
                step("2", "Scan the code it shows")
            }
            Spacer()
            if let error { Text(error).font(.callout).foregroundStyle(.red) }
            VStack(spacing: 12) {
                if DataScannerViewController.isSupported {
                    Button { startScanning() } label: {
                        Text("Scan Code").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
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
            .overlay(alignment: .bottom) {
                Text("Point at the code on your Mac")
                    .font(.headline).padding(.horizontal, 18).padding(.vertical, 12)
                    .background(.regularMaterial, in: .capsule).padding(.bottom, 32)
            }
        }
    }

    private func step(_ number: String, _ text: String) -> some View {
        HStack(spacing: 12) {
            Text(number).font(.subheadline.bold()).foregroundStyle(.indigo)
                .frame(width: 28, height: 28).background(.indigo.opacity(0.14), in: .circle)
            Text(text)
        }
    }

    private func startScanning() {
        Task {
            if await AVCaptureDevice.requestAccess(for: .video) { error = nil; isScanning = true } else {
                error = "Camera access is off. Turn it on in Settings, or copy the code on your Mac and paste it here."
            }
        }
    }

    @discardableResult
    private func use(_ code: String) -> Bool {
        guard let pairing = Pairing(code: code) else {
            error = "That isn't an iPhoneMouse pairing code."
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
