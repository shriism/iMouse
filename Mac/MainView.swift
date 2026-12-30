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
        .frame(width: 440)
        .fixedSize()
        .tint(.indigo)
        .confirmationDialog("Reset pairing?", isPresented: $confirmsReset) {
            Button("Reset", role: .destructive) { server.resetPairing() }
        } message: {
            Text("Your iPhone will stop working with this Mac until you scan the new code.")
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
            VStack(alignment: .leading, spacing: 3) {
                Text("iPhoneMouse").font(.title2.weight(.semibold))
                Label {
                    Text(server.statusText)
                } icon: {
                    Circle().fill(statusColor).frame(width: 8, height: 8)
                }
                .foregroundStyle(.secondary)
            }
        }
    }

    private var statusColor: Color {
        if !server.canControl || server.problem != nil { return .orange }
        return server.phoneName == nil ? .gray : .green
    }

    private var permissionCard: some View {
        Card {
            Text("Allow cursor control").font(.headline)
            Text("macOS asks you to approve any app that moves the cursor. Turn on iPhoneMouse under Accessibility.")
                .foregroundStyle(.secondary)
            Button("Open Settings") { server.requestPermission() }.buttonStyle(.borderedProminent)
        }
    }

    private var pairingCard: some View {
        Card {
            Text("Pair your iPhone").font(.headline)
            Text("Open iPhoneMouse on your iPhone and scan this code. You only need to do this once.")
                .foregroundStyle(.secondary)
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
            HStack {
                Text("Can't scan? Copy the code, then paste it on your iPhone.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button(copied ? "Copied" : "Copy Code") { copyCode() }
            }
            Text("Anyone with this code can control this Mac, so don't share it.")
                .font(.callout).foregroundStyle(.secondary)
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
                        Button(showsCode ? "Hide Pairing Code" : "Show Pairing Code") { showsCode.toggle() }
                    } else {
                        Button("Disconnect") { server.disconnect() }
                    }
                    Spacer()
                    Button("Reset Pairing…", role: .destructive) { confirmsReset = true }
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
