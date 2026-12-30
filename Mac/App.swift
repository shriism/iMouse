import AppKit
import SwiftUI

@main
enum Main {
    @MainActor private static let delegate = AppDelegate()

    @MainActor static func main() {
        NSApplication.shared.delegate = delegate
        NSApplication.shared.run()
    }
}

/// Shows the same panel in two places: under the menu bar icon, and in a window when the app itself is opened.
///
/// This is AppKit rather than `MenuBarExtra` because the icon can be hidden, and the window must still open then.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let server = MouseServer()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()
    private var window: NSWindow?
    private var hidesIconObserver: NSKeyValueObservation?

    func applicationDidFinishLaunching(_: Notification) {
        popover.behavior = .transient
        popover.contentViewController = makePanel()
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover)
        hidesIconObserver = UserDefaults.standard.observe(\.hidesMenuBarIcon, options: .initial) { [weak self] _, _ in
            DispatchQueue.main.async { self?.applyIconVisibility() }
        }
        updateIcon()
        if !server.isSetUp { showWindow() }
    }

    /// Opening the app again while it runs. With the icon hidden, this is the way back in.
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        showWindow()
        return false
    }

    private func makePanel() -> NSViewController {
        let panel = PanelView(server: server)
        let controller = NSHostingController(rootView: panel)
        controller.sizingOptions = .preferredContentSize
        return controller
    }

    private func applyIconVisibility() {
        let isHidden = UserDefaults.standard.hidesMenuBarIcon
        // The popover hangs off the icon, so carry on in the window instead.
        if isHidden, popover.isShown {
            popover.close()
            showWindow()
        }
        statusItem.isVisible = !isHidden
    }

    @objc private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown { return popover.close() }
        window?.close()
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func showWindow() {
        popover.close()
        if window == nil {
            let new = NSWindow(contentViewController: makePanel())
            new.title = "iPhoneMouse"
            new.styleMask = [.titled, .closable, .fullSizeContentView]
            new.titleVisibility = .hidden
            new.titlebarAppearsTransparent = true
            new.isMovableByWindowBackground = true
            new.isReleasedWhenClosed = false
            new.collectionBehavior = .moveToActiveSpace
            new.standardWindowButton(.miniaturizeButton)?.isHidden = true
            new.standardWindowButton(.zoomButton)?.isHidden = true
            new.center()
            window = new
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    private func updateIcon() {
        withObservationTracking {
            let isConnected = server.phoneName != nil
            statusItem.button?.image = NSImage(
                systemSymbolName: isConnected ? "computermouse.fill" : "computermouse",
                accessibilityDescription: isConnected ? "iPhoneMouse, connected" : "iPhoneMouse, not connected")
        } onChange: { [weak self] in
            DispatchQueue.main.async { self?.updateIcon() }
        }
    }
}

extension UserDefaults {
    /// Named after its key, which key-value observing requires.
    @objc dynamic var hidesMenuBarIcon: Bool { bool(forKey: "hidesMenuBarIcon") }
}
