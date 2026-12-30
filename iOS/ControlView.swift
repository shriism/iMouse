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
                case .air, .desk: mouse
                }
            }
            .frame(maxHeight: .infinity)

            toolbar
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(.systemGroupedBackground))
        .onAppear { model.updateSensors() }
        .onDisappear { model.updateSensors() }
        .onChange(of: model.link.isOn) { model.updateSensors() }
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
        HStack(spacing: 2) {
            Circle().fill(statusColor).frame(width: 9, height: 9)
                .accessibilityLabel(model.link.status == .connected ? "Connected" : "Not connected")
                .padding(.trailing, 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.link.macName).font(.headline).lineLimit(1)
                if let statusText { Text(statusText).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer()
            headerButton(model.link.isOn ? "Disconnect" : "Connect", "power") { model.link.setOn(!model.link.isOn) }
                .foregroundStyle(powerColor)
            headerButton(model.link.isMacLocked ? "Mac is locked" : "Lock Mac", showsOpenLock ? "lock.open" : "lock.fill") {
                model.command(.lockScreen)
            }
            .foregroundStyle(lockColor)
            .disabled(!showsOpenLock)
            headerButton("Settings", "gearshape") { sheet = .settings }
                .foregroundStyle(.primary)
        }
    }

    private func headerButton(_ label: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.body.weight(.medium)).frame(width: 44, height: 44).contentShape(.rect)
        }
        .accessibilityLabel(label)
    }

    /// Open only when the Mac is known to be unlocked, which is also the only time it can be locked.
    private var showsOpenLock: Bool { model.link.status == .connected && !model.link.isMacLocked }

    private var lockColor: Color {
        if model.link.status != .connected { return .gray.opacity(0.5) }
        return model.link.isMacLocked ? .red : .primary
    }

    /// Green when connected, red when switched off, orange in between.
    private var powerColor: Color {
        switch model.link.status {
        case .connected: .green
        case .off: .red
        case .searching, .needsApproval, .needsPermission, .needsUpdate: .orange
        }
    }

    private var statusColor: Color {
        switch model.link.status {
        case .connected: .green
        case .off, .searching: .gray
        case .needsApproval, .needsPermission, .needsUpdate: .orange
        }
    }

    /// Only says something when the user has to act.
    private var statusText: String? {
        switch model.link.status {
        case .connected, .off: nil
        case .needsApproval: "Approve on your Mac"
        case .needsPermission: "Allow Accessibility on your Mac"
        case .needsUpdate: "Update both apps"
        case .searching: model.link.localNetworkDenied ? "Allow Local Network in Settings" : nil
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

    /// Air and Desk share one layout.
    private var mouse: some View {
        VStack(spacing: 10) {
            mouseButtons
            pausePad.frame(height: 140)
        }
    }

    /// Hold to move the phone without moving the cursor. Also shows what's stopping Desk mode, if anything.
    private var pausePad: some View {
        RoundedRectangle(cornerRadius: 26, style: .continuous)
            .fill(model.isPaused ? Color.indigo.opacity(0.18) : Color(.secondarySystemGroupedBackground))
            .overlay {
                if let deskProblem {
                    Text(deskProblem).font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Image(systemName: "pause.fill").font(.title2)
                        .foregroundStyle(model.isPaused ? Color.indigo : Color.secondary)
                }
            }
            .overlay {
                if model.mode == .desk, model.desk.status == .noPermission {
                    Button { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) } label: {
                        Color.clear.contentShape(.rect)
                    }
                    .accessibilityLabel("Allow Camera in Settings")
                } else {
                    PressArea(label: "Hold to pause") { model.isPaused = $0 }
                }
            }
    }

    private var deskProblem: String? {
        guard model.mode == .desk else { return nil }
        return switch model.desk.status {
        case .starting, .tracking, .lifted: nil
        case .tooDark: "Too dark"
        case .tooPlain: "Ceiling too plain"
        case .noPermission: "Allow Camera in Settings"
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
