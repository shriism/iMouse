import CoreImage.CIFilterBuiltins
import MouseCore
import ServiceManagement
import SwiftUI

struct PanelView: View {
    let server: MouseServer

    @AppStorage("hidesMenuBarIcon") private var hidesIcon = false
    @AppStorage("asksBeforeConnecting") private var asksFirst = false
    @AppStorage("keepsMacAwake") private var keepsAwake = false
    @State private var opensAtLogin = false
    @State private var showsCode = false
    @State private var asksToReset = false
    @State private var copied = false

    private var isConnected: Bool { server.phoneName != nil }

    var body: some View {
        VStack(spacing: 12) {
            status
            if !server.canControl { permission }
            if !isConnected, !server.hasPairedBefore || showsCode { code }
            settings
            if server.hasPairedBefore { pairing }
            Button("Quit") { NSApp.terminate(nil) }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .keyboardShortcut("q").padding(.top, 2)
        }
        .padding(16)
        .frame(width: 300)
        .fixedSize()
        .tint(.indigo)
        .onAppear {
            opensAtLogin = SMAppService.mainApp.status == .enabled
            asksToReset = false
        }
    }

    // MARK: Status

    private var status: some View {
        VStack(spacing: 12) {
            Image(systemName: "computermouse.fill")
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 64, height: 64)
                .background(.indigo.gradient, in: .rect(cornerRadius: 18))
                .accessibilityHidden(true)
            HStack(spacing: 7) {
                Circle().fill(statusColor).frame(width: 9, height: 9).accessibilityHidden(true)
                Text(server.statusText).font(.title3.weight(.semibold))
            }
        }
        .padding(.top, 14)
        .padding(.bottom, 8)
    }

    private var statusColor: Color {
        if !server.canControl || server.problem != nil { return .orange }
        return isConnected ? .green : .gray
    }

    private var permission: some View {
        Button { server.requestPermission() } label: {
            Text("Allow Accessibility").fontWeight(.semibold).foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(.indigo, in: .rect(cornerRadius: 14))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    // MARK: Cards

    private var code: some View {
        VStack(spacing: 12) {
            if let image = qrImage(server.pairing.code) {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 196, height: 196)
                    .padding(12)
                    .background(.white, in: .rect(cornerRadius: 14))
                    .accessibilityLabel("Pairing QR code")
            }
            Button(copied ? "Copied" : "Copy Code") { copyCode() }.buttonStyle(.plain).foregroundStyle(.indigo)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .card()
    }

    private var settings: some View {
        VStack(spacing: 0) {
            toggle("Open at login", $opensAtLogin)
                .onChange(of: opensAtLogin) { _, isOn in setOpensAtLogin(isOn) }
            line
            toggle("Hide menu bar icon", $hidesIcon)
            line
            toggle("Ask before connecting", $asksFirst)
            line
            toggle("Keep Mac awake", $keepsAwake)
        }
        .card()
    }

    private var pairing: some View {
        VStack(spacing: 0) {
            if isConnected {
                row("Disconnect") { server.disconnect() }
            } else {
                row(showsCode ? "Hide code" : "Show code") { showsCode.toggle() }
            }
            line
            if asksToReset {
                HStack {
                    Button("Cancel") { asksToReset = false }.foregroundStyle(.secondary)
                    Spacer()
                    Button("Unpair iPhone") { asksToReset = false; server.resetPairing() }
                        .foregroundStyle(.red).fontWeight(.semibold)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 14)
                .frame(minHeight: 42)
            } else {
                row("Unpair iPhone", color: .red) { asksToReset = true }
            }
        }
        .card()
    }

    private var line: some View { Divider().padding(.leading, 14) }

    private func toggle(_ title: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) { Text(title).frame(maxWidth: .infinity, alignment: .leading) }
            .toggleStyle(.switch)
            .controlSize(.small)
            .padding(.horizontal, 14)
            .frame(minHeight: 42)
    }

    private func row(_ title: String, color: Color = .primary, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).foregroundStyle(color)
                .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
                .padding(.horizontal, 14)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    // MARK: Actions

    private func setOpensAtLogin(_ isOn: Bool) {
        let service = SMAppService.mainApp
        guard isOn != (service.status == .enabled) else { return }
        do { if isOn { try service.register() } else { try service.unregister() } } catch { NSSound.beep() }
        opensAtLogin = service.status == .enabled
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

/// Asks whether to let a phone connect.
struct RequestView: View {
    let name: String
    let onAllow: () -> Void
    let onDecline: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "iphone")
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 64, height: 64)
                .background(.indigo.gradient, in: .rect(cornerRadius: 18))
                .accessibilityHidden(true)
            Text("Let \(name) control this Mac?").font(.title3.weight(.semibold)).multilineTextAlignment(.center)
            HStack(spacing: 10) {
                button("Don't Allow", .primary, .primary.opacity(0.08), onDecline)
                button("Allow", .white, .indigo, onAllow)
            }
        }
        .padding(20)
        .frame(width: 300)
        .fixedSize()
    }

    private func button(_ title: String, _ text: Color, _ fill: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).fontWeight(.semibold).foregroundStyle(text)
                .frame(maxWidth: .infinity, minHeight: 42)
                .background(fill, in: .rect(cornerRadius: 13))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

private extension View {
    func card() -> some View { background(.primary.opacity(0.06), in: .rect(cornerRadius: 14)) }
}
