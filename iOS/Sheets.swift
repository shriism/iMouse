import MouseCore
import SwiftUI

struct CommandGrid: View {
    struct Item: Identifiable {
        let command: Command, title: String, icon: String
        var id: Command { command }
        init(_ command: Command, _ title: String, _ icon: String) { self.command = command; self.title = title; self.icon = icon }
    }

    static let shortcuts: [Item] = [
        .init(.missionControl, "Mission Control", "rectangle.3.group"), .init(.showDesktop, "Desktop", "menubar.dock.rectangle"), .init(.switchApp, "Last App", "arrow.left.arrow.right"),
        .init(.previousSpace, "Space Left", "arrow.left.square"), .init(.nextSpace, "Space Right", "arrow.right.square"), .init(.spotlight, "Spotlight", "magnifyingglass"),
        .init(.copy, "Copy", "doc.on.doc"), .init(.paste, "Paste", "doc.on.clipboard"), .init(.cut, "Cut", "scissors"),
        .init(.undo, "Undo", "arrow.uturn.backward"), .init(.redo, "Redo", "arrow.uturn.forward"), .init(.selectAll, "Select All", "selection.pin.in.out"),
        .init(.back, "Back", "chevron.left"), .init(.forward, "Forward", "chevron.right"), .init(.newTab, "New Tab", "plus.square.on.square"),
        .init(.closeWindow, "Close", "xmark.square"), .init(.screenshot, "Screenshot", "camera.viewfinder"), .init(.escape, "Escape", "escape"),
    ]
    static let media: [Item] = [
        .init(.previousTrack, "Previous", "backward.fill"), .init(.playPause, "Play/Pause", "playpause.fill"), .init(.nextTrack, "Next", "forward.fill"),
        .init(.volumeDown, "Quieter", "speaker.wave.1.fill"), .init(.mute, "Mute", "speaker.slash.fill"), .init(.volumeUp, "Louder", "speaker.wave.3.fill"),
        .init(.arrowLeft, "Slide Back", "arrow.left"), .init(.escape, "End Show", "stop.fill"), .init(.arrowRight, "Next Slide", "arrow.right"),
    ]

    let title: String
    let items: [Item]
    let model: AppModel

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(items) { item in
                        Button { model.command(item.command) } label: {
                            VStack(spacing: 8) {
                                Image(systemName: item.icon).font(.system(size: 21, weight: .medium)).frame(height: 26)
                                Text(item.title).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                            }
                            .frame(maxWidth: .infinity, minHeight: 80)
                            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 18))
                        }
                        .foregroundStyle(.primary)
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents(items.count > 9 ? [.medium, .large] : [.medium])
        .presentationDragIndicator(.visible)
    }
}

struct KeyboardSheet: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text("Typing on \(model.link.macName)").font(.headline).lineLimit(1)
                Spacer()
                Button("Done") { dismiss() }.fontWeight(.semibold)
            }
            HStack(spacing: 8) {
                key(.escape, "Escape", "escape")
                key(.tab, "Tab", "arrow.right.to.line")
                key(.arrowLeft, "Left", "arrow.left")
                key(.arrowDown, "Down", "arrow.down")
                key(.arrowUp, "Up", "arrow.up")
                key(.arrowRight, "Right", "arrow.right")
            }
            KeyCapture(onText: model.type) { model.link.send(.command(.delete)) }.frame(width: 1, height: 1)
        }
        .padding(20)
        .presentationDetents([.height(150)])
    }

    private func key(_ command: Command, _ label: String, _ icon: String) -> some View {
        Button { model.command(command) } label: {
            Image(systemName: icon).font(.body.weight(.medium)).frame(maxWidth: .infinity, minHeight: 46)
                .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 12))
        }
        .foregroundStyle(.primary)
        .accessibilityLabel(label)
    }
}

struct SettingsView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmsForget = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Cursor speed") {
                    ForEach(Mode.allCases) { mode in
                        slider(mode.title, Binding(get: { model.sensitivity[mode] ?? 1 }, set: { model.sensitivity[mode] = $0 }))
                    }
                }
                Section("Scrolling") {
                    slider("Speed", $model.scrollSpeed)
                    Toggle("Natural direction", isOn: $model.naturalScrolling)
                }
                Section {
                    Toggle("Tap to click", isOn: $model.tapToClick)
                    Toggle("Vibrate on click", isOn: $model.haptics)
                } footer: {
                    Text("On the touchpad, tap with two fingers to right-click. To drag, tap, then touch again and move. Swipe with three fingers to switch spaces or open Mission Control.")
                }
                Section {
                    Button("Forget This Mac", role: .destructive) { confirmsForget = true }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Forget \(model.link.macName)?", isPresented: $confirmsForget, titleVisibility: .visible) {
                Button("Forget", role: .destructive) { dismiss(); model.link.forget() }
            } message: { Text("You'll need to scan the code on your Mac to use it again.") }
        }
    }

    private func slider(_ title: String, _ value: Binding<Double>) -> some View {
        HStack(spacing: 16) {
            Text(title).frame(width: 84, alignment: .leading)
            Slider(value: value, in: 0.3...3).accessibilityLabel("\(title) speed")
        }
    }
}
