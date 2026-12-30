import MouseCore
import SwiftUI

@main
struct MacApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var server = MouseServer()

    var body: some Scene {
        MenuBarExtra {
            MenuContent(server: server)
        } label: {
            MenuIcon(isConnected: server.phoneName != nil, delegate: delegate)
        }

        Window("iPhoneMouse", id: "main") {
            MainView(server: server)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(server.isSetUp ? .suppressed : .presented)
        .restorationBehavior(.disabled)
    }
}

/// Opening the app again while it runs shows its window, in case the menu bar icon is hidden behind the notch.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var showWindow: (() -> Void)?

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        showWindow?()
        return false
    }
}

private struct MenuIcon: View {
    let isConnected: Bool
    let delegate: AppDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: isConnected ? "computermouse.fill" : "computermouse")
            .onAppear {
                delegate.showWindow = {
                    openWindow(id: "main")
                    NSApp.activate()
                }
            }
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
        Divider()
        Button("Quit iPhoneMouse") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
