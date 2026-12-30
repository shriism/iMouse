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
                case .shortcuts: CommandGrid(items: CommandGrid.shortcuts, model: model)
                case .media: CommandGrid(items: CommandGrid.media, showsTitles: false, model: model)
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
            Circle().fill(statusColor).frame(width: 9, height: 9)
                .accessibilityLabel(model.link.status == .connected ? "Connected" : "Not connected")
            VStack(alignment: .leading, spacing: 1) {
                Text(model.link.macName).font(.headline).lineLimit(1)
                if let statusText { Text(statusText).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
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

    /// Only says something when the user has to act.
    private var statusText: String? {
        switch model.link.status {
        case .connected: nil
        case .needsPermission: "Allow Accessibility on your Mac"
        case .needsUpdate: "Update both apps"
        case .searching:
            if model.link.localNetworkDenied { "Allow Local Network in Settings" }
            else if model.link.isSlowToConnect { "Open iPhoneMouse on your Mac" }
            else { nil }
        }
    }

    // MARK: Modes

    private var touchpad: some View {
        VStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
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

    /// Hold to move the phone without moving the cursor.
    private var pausePad: some View {
        RoundedRectangle(cornerRadius: 26, style: .continuous)
            .fill(model.isPaused ? Color.indigo.opacity(0.18) : Color(.secondarySystemGroupedBackground))
            .overlay {
                Image(systemName: "pause.fill").font(.title2)
                    .foregroundStyle(model.isPaused ? Color.indigo : Color.secondary)
            }
            .overlay { PressArea(label: "Hold to pause") { model.isPaused = $0 } }
    }

    private var air: some View {
        VStack(spacing: 10) {
            mouseButtons
            pausePad.frame(height: 140)
        }
    }

    private var desk: some View {
        VStack(spacing: 10) {
            mouseButtons
            pausePad.frame(height: 76)
            // Left empty for the palm, which would otherwise hold the pause pad down.
            VStack(spacing: 6) {
                if let deskProblem { Text(deskProblem).font(.subheadline).foregroundStyle(.secondary) }
                if model.desk.status == .noPermission {
                    Button("Open Settings") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
                        .buttonStyle(.bordered).padding(.top, 4)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity)
            .frame(height: 150)
        }
    }

    private var deskProblem: String? {
        switch model.desk.status {
        case .starting, .tracking, .lifted: nil
        case .tooDark: "Too dark"
        case .tooPlain: "Ceiling too plain"
        case .noPermission: "Camera is off"
        case .unavailable: "Camera unavailable"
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
            Image(systemName: icon).font(.system(size: 21, weight: .medium))
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(.rect)
        }
        .foregroundStyle(.secondary)
        .accessibilityLabel(title)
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
                PressArea(label: "\(label) mouse button") { isPressed = $0; onChange($0) }
            }
    }
}
