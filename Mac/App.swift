import MouseCore
import SwiftUI

@main
struct MacApp: App {
    @State private var server = MouseServer()

    var body: some Scene {
        MenuBarExtra {
            MenuContent(server: server)
        } label: {
            Image(systemName: server.phoneName == nil ? "computermouse" : "computermouse.fill")
        }

        Window("iPhoneMouse", id: "main") {
            MainView(server: server)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(server.isSetUp ? .suppressed : .presented)
        .restorationBehavior(.disabled)
    }
}

private struct MenuContent: View {
    let server: MouseServer
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(server.statusText)
        Divider()
        Button("Open iPhoneMouse…") {
            openWindow(id: "main")
            NSApp.activate()
        }
        if server.phoneName != nil { Button("Disconnect") { server.disconnect() } }
        Divider()
        Button("Quit iPhoneMouse") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
