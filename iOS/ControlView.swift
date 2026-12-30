import MouseCore
import SwiftUI

struct ControlView: View {
    @Bindable var model: AppModel
    @State private var sheet: Sheet?

    enum Sheet: Identifiable { case shortcuts, media, keyboard, settings; var id: Self { self } }

    var body: some View {
        VStack(spacing: 14) {
            header
            Picker("Mode", selection: $model.mode) {
                ForEach(Mode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)

            Group {
                switch model.mode {
                case .touch: touchpad
                case .air: air
                case .desk: desk
                }
            }
            .frame(maxHeight: .infinity)

            // In Desk mode a palm rests here, so nothing may react to touch.
            if model.mode != .desk { toolbar }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(.systemGroupedBackground))
        .onAppear { model.pairingChanged() }
        .onDisappear { model.pairingChanged() }
        .persistentSystemOverlays(.hidden)
        .defersSystemGestures(on: .all)
        .sheet(item: $sheet) { sheet in
            Group {
                switch sheet {
                case .shortcuts: CommandGrid(title: "Shortcuts", items: CommandGrid.shortcuts, model: model)
                case .media: CommandGrid(title: "Media and slides", items: CommandGrid.media, model: model)
                case .keyboard: KeyboardSheet(model: model)
                case .settings: SettingsView(model: model)
                }
            }
            .tint(.indigo)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            Circle().fill(statusColor).frame(width: 9, height: 9).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.link.macName).font(.headline).lineLimit(1)
                Text(statusText).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            Button { sheet = .settings } label: {
                Image(systemName: "gearshape").font(.body.weight(.medium)).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Settings")
        }
    }

    private var statusColor: Color {
        switch model.link.status {
        case .connected: .green
        case .searching: .gray
        case .needsPermission, .needsUpdate: .orange
        }
    }

    private var statusText: String {
        switch model.link.status {
        case .connected: model.link.latency.map { "Connected · \($0) ms" } ?? "Connected"
        case .needsPermission: "On your Mac, allow iPhoneMouse under Accessibility"
        case .needsUpdate: "Update iPhoneMouse on both devices"
        case .searching:
            if model.link.localNetworkDenied { "Turn on Local Network for iPhoneMouse in Settings" }
            else if model.link.isSlowToConnect { "Can't find your Mac. Check that iPhoneMouse is open there and Wi-Fi is on for both." }
            else { "Connecting…" }
        }
    }

    // MARK: Modes

    private var touchpad: some View {
        VStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
                .overlay {
                    Text("Tap to click · Two fingers to scroll")
                        .font(.footnote).foregroundStyle(.tertiary).accessibilityHidden(true)
                }
                .overlay { TouchpadArea(tapToClick: model.tapToClick, onAction: model.perform) }
            HStack(spacing: 10) {
                MouseKey(label: "Left", radius: 22) { model.button(.left, isDown: $0) }
                MouseKey(label: "Right", radius: 22) { model.button(.right, isDown: $0) }
            }
            .frame(height: 84)
        }
    }

    private var mouseButtons: some View {
        HStack(spacing: 8) {
            MouseKey(label: "Left", radius: 26) { model.button(.left, isDown: $0) }
            Capsule()
                .fill(Color(.secondarySystemGroupedBackground))
                .overlay { Image(systemName: "chevron.up.chevron.down").foregroundStyle(.secondary) }
                .overlay {
                    WheelArea(onScroll: model.scroll) {
                        model.button(.middle, isDown: true)
                        model.button(.middle, isDown: false)
                    }
                }
                .frame(width: 64)
            MouseKey(label: "Right", radius: 26) { model.button(.right, isDown: $0) }
        }
    }

    private var air: some View {
        VStack(spacing: 10) {
            mouseButtons
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(model.isPaused ? Color.indigo.opacity(0.18) : Color(.secondarySystemGroupedBackground))
                .overlay {
                    VStack(spacing: 6) {
                        Text(model.isPaused ? "Cursor paused" : "Hold to pause").font(.headline)
                        Text(model.isPaused ? "Move your phone back, then let go." : "Point the top of your phone at the screen and tilt to move.")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .padding(20)
                }
                .overlay { PressArea(label: "Hold to pause") { model.isPaused = $0 } }
                .frame(height: 140)
        }
    }

    private var desk: some View {
        VStack(spacing: 10) {
            mouseButtons
            VStack(spacing: 6) {
                Text(deskMessage.title).font(.headline)
                Text(deskMessage.detail).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if model.desk.status == .noPermission {
                    Button("Open Settings") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
                        .buttonStyle(.bordered).padding(.top, 4)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity)
            .frame(height: 200)
        }
    }

    private var deskMessage: (title: String, detail: String) {
        switch model.desk.status {
        case .starting: ("Starting…", "Lay your phone flat, screen up.")
        case .tracking: ("Slide to move", "Rest your palm here. Keep the front camera uncovered, and lift the phone to reposition it.")
        case .lifted: ("Lifted", "Set your phone down flat to carry on.")
        case .tooDark: ("Too dark", "Desk mode needs to see the ceiling. Uncover the front camera, turn on a light, or use Touchpad.")
        case .tooPlain: ("Can't see enough detail", "Move so that a light, a wall edge or a fixture is above your phone, or use Touchpad.")
        case .noPermission: ("Camera access is off", "Desk mode watches the ceiling through the front camera to follow your phone. Images stay on your iPhone.")
        case .unavailable: ("Desk mode isn't available", "The front camera couldn't be started.")
        }
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack {
            tool("Keyboard", "keyboard", .keyboard)
            tool("Shortcuts", "square.grid.2x2", .shortcuts)
            tool("Media", "playpause", .media)
        }
        .padding(.vertical, 4)
    }

    private func tool(_ title: String, _ icon: String, _ target: Sheet) -> some View {
        Button { sheet = target } label: {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 19, weight: .medium)).frame(height: 22)
                Text(title).font(.caption2.weight(.medium))
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(.rect)
        }
        .foregroundStyle(.secondary)
    }
}

private struct MouseKey: View {
    let label: String
    let radius: CGFloat
    let onChange: (Bool) -> Void
    @State private var isPressed = false

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(isPressed ? Color.indigo : Color(.secondarySystemGroupedBackground))
            .overlay {
                Text(label).font(.subheadline.weight(.medium)).foregroundStyle(isPressed ? .white : .secondary)
            }
            .overlay {
                PressArea(label: "\(label) mouse button") { isPressed = $0; onChange($0) }
            }
    }
}
