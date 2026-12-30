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
    private var requestPanel: NSPanel?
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
        updateRequest()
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
            new.title = "iMouse"
            new.styleMask = [.titled, .closable, .fullSizeContentView]
            new.titleVisibility = .hidden
            new.titlebarAppearsTransparent = true
            new.isMovableByWindowBackground = true
            new.isReleasedWhenClosed = false
            new.collectionBehavior = .moveToActiveSpace
            new.standardWindowButton(.miniaturizeButton)?.isHidden = true
            new.standardWindowButton(.zoomButton)?.isHidden = true
            new.setContentSize(new.contentViewController!.view.fittingSize) // Or it centres as if empty.
            new.center()
            window = new
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// Shows the approval pop-up for as long as a phone is waiting.
    private func updateRequest() {
        let name = withObservationTracking { server.requestName } onChange: { [weak self] in
            DispatchQueue.main.async { self?.updateRequest() }
        }
        requestPanel?.close()
        requestPanel = nil
        guard let name else { return }
        let view = RequestView(name: name, onAllow: server.approveRequest, onDecline: server.declineRequest)
        let panel = NSPanel(contentViewController: NSHostingController(rootView: view))
        panel.styleMask = [.titled, .fullSizeContentView, .nonactivatingPanel]
        panel.title = "iMouse"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.setContentSize(panel.contentViewController!.view.fittingSize)
        panel.center()
        panel.orderFrontRegardless()
        requestPanel = panel
    }

    private func updateIcon() {
        withObservationTracking {
            let isConnected = server.phoneName != nil
            statusItem.button?.image = NSImage(
                systemSymbolName: isConnected ? "computermouse.fill" : "computermouse",
                accessibilityDescription: isConnected ? "iMouse, connected" : "iMouse, not connected")
        } onChange: { [weak self] in
            DispatchQueue.main.async { self?.updateIcon() }
        }
    }
}
