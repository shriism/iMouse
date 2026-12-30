import CoreImage.CIFilterBuiltins
import MouseCore
import ServiceManagement
import SwiftUI

struct MainView: View {
    let server: MouseServer
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var showsCode = false
    @State private var confirmsReset = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            if !server.canControl { permissionCard }
            if server.phoneName == nil, !server.hasPairedBefore || showsCode { pairingCard }
            settingsCard
        }
        .padding(24)
        .frame(width: 340)
        .fixedSize()
        .tint(.indigo)
        .confirmationDialog("Reset pairing?", isPresented: $confirmsReset) {
            Button("Reset", role: .destructive) { server.resetPairing() }
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "computermouse.fill")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .background(.indigo.gradient, in: .rect(cornerRadius: 13))
                .accessibilityHidden(true)
            Text(server.statusText).font(.title3.weight(.semibold))
            Spacer()
            Circle().fill(statusColor).frame(width: 10, height: 10).accessibilityHidden(true)
        }
    }

    private var statusColor: Color {
        if !server.canControl || server.problem != nil { return .orange }
        return server.phoneName == nil ? .gray : .green
    }

    private var permissionCard: some View {
        Card {
            Button { server.requestPermission() } label: {
                Text("Allow Accessibility").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
        }
    }

    private var pairingCard: some View {
        Card {
            if let image = qrImage(server.pairing.code) {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 208, height: 208)
                    .padding(12)
                    .background(.white, in: .rect(cornerRadius: 12))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .accessibilityLabel("Pairing QR code")
            }
            Button(copied ? "Copied" : "Copy Code") { copyCode() }.frame(maxWidth: .infinity)
        }
    }

    private var settingsCard: some View {
        Card {
            Toggle("Open at login", isOn: $opensAtLogin)
                .onChange(of: opensAtLogin) { _, isOn in
                    let service = SMAppService.mainApp
                    guard isOn != (service.status == .enabled) else { return }
                    do { if isOn { try service.register() } else { try service.unregister() } } catch { NSSound.beep() }
                    opensAtLogin = service.status == .enabled
                }
            if server.hasPairedBefore {
                Divider()
                HStack {
                    if server.phoneName == nil {
                        Button(showsCode ? "Hide Code" : "Show Code") { showsCode.toggle() }
                    }
                    Spacer()
                    Button("Reset…", role: .destructive) { confirmsReset = true }
                }
            }
        }
    }

    private func copyCode() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(server.pairing.code, forType: .string)
        // Asks clipboard managers not to keep it.
        pasteboard.setString("", forType: .init("org.nspasteboard.ConcealedType"))
        copied = true
        Task { try? await Task.sleep(for: .seconds(2)); copied = false }
    }

    private func qrImage(_ string: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        guard let output = filter.outputImage, let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: image, size: output.extent.size)
    }
}

private struct Card<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 14))
    }
}
