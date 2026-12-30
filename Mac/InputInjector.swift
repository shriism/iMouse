import AppKit
import Carbon.HIToolbox
import MouseCore

/// Posts mouse and keyboard events to macOS. Needs the Accessibility permission to have any effect.
@MainActor
final class InputInjector {
    private let source = CGEventSource(stateID: .hidSystemState)
    private var held: Set<MouseButton> = []
    private var clicks = ClickCounter()
    private var clickCount = 1
    private var position = CGPoint.zero
    private var lastMove = 0.0
    private var scrollRemainder = SIMD2<Double>.zero
    private var glide: Timer?

    // MARK: Pointer

    /// Posted events take a moment to land, so during a movement trust our own position over the system's.
    private func currentPosition() -> CGPoint {
        let now = CACurrentMediaTime()
        if now - lastMove > 0.15, let actual = CGEvent(source: nil)?.location { position = actual }
        lastMove = now
        return position
    }

    private static func displays() -> [CGRect] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &count)
        return ids.prefix(Int(count)).map(CGDisplayBounds)
    }

    func move(dx: CGFloat, dy: CGFloat) {
        stopGlide()
        let start = currentPosition()
        position = clampToDisplays(CGPoint(x: start.x + dx, y: start.y + dy), Self.displays())
        let button = held.contains(.left) ? MouseButton.left : held.first
        let type: CGEventType = switch button {
        case .left: .leftMouseDragged
        case .right: .rightMouseDragged
        case .middle: .otherMouseDragged
        case nil: .mouseMoved
        }
        let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: position, mouseButton: cgButton(button ?? .left))
        event?.setIntegerValueField(.mouseEventDeltaX, value: Int64(dx.rounded()))
        event?.setIntegerValueField(.mouseEventDeltaY, value: Int64(dy.rounded()))
        if button != nil { event?.setIntegerValueField(.mouseEventClickState, value: Int64(clickCount)) }
        event?.post(tap: .cghidEventTap)
    }

    func button(_ button: MouseButton, isDown: Bool, startsNewClick: Bool) {
        guard held.contains(button) != isDown else { return }
        stopGlide()
        let point = currentPosition()
        if isDown {
            held.insert(button)
            clickCount = clicks.press(button, at: point, time: CACurrentMediaTime(), interval: NSEvent.doubleClickInterval, startsNew: startsNewClick)
        } else {
            held.remove(button)
        }
        let type: CGEventType = switch button {
        case .left: isDown ? .leftMouseDown : .leftMouseUp
        case .right: isDown ? .rightMouseDown : .rightMouseUp
        case .middle: isDown ? .otherMouseDown : .otherMouseUp
        }
        let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: cgButton(button))
        event?.setIntegerValueField(.mouseEventClickState, value: Int64(clickCount))
        event?.post(tap: .cghidEventTap)
    }

    private func cgButton(_ button: MouseButton) -> CGMouseButton {
        switch button {
        case .left: .left
        case .right: .right
        case .middle: .center
        }
    }

    func releaseEverything() {
        stopGlide()
        for button in held { self.button(button, isDown: false, startsNewClick: false) }
    }

    // MARK: Scrolling

    func scroll(dx: Double, dy: Double, phase: ScrollPhase) {
        stopGlide()
        switch phase {
        case .began:
            scrollRemainder = .zero
            postScroll(.zero, phase: 1, momentum: 0)
        case .changed:
            postScroll([dx, dy], phase: 2, momentum: 0)
        case .ended:
            postScroll(.zero, phase: 4, momentum: 0)
            startGlide([dx, dy])
        }
    }

    private func postScroll(_ delta: SIMD2<Double>, phase: Int64, momentum: Int64) {
        scrollRemainder += delta
        let whole = scrollRemainder.rounded(.towardZero)
        scrollRemainder -= whole
        let limit = 10_000.0
        let x = Int32(max(-limit, min(limit, whole.x))), y = Int32(max(-limit, min(limit, whole.y)))
        let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0)
        event?.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event?.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        event?.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        event?.post(tap: .cghidEventTap)
    }

    /// Keeps scrolling after the fingers lift, slowing down like a trackpad does.
    private func startGlide(_ initial: SIMD2<Double>) {
        var velocity = initial.clamped(lowerBound: .init(repeating: -8000), upperBound: .init(repeating: 8000))
        guard abs(velocity.x) + abs(velocity.y) > 80 else { return }
        var last = CACurrentMediaTime()
        postScroll(.zero, phase: 0, momentum: 1)
        let timer = Timer(timeInterval: 1 / 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = CACurrentMediaTime(), dt = min(now - last, 0.05)
                last = now
                velocity *= exp(-dt / 0.35)
                if abs(velocity.x) + abs(velocity.y) < 20 { self.stopGlide() } else {
                    self.postScroll(velocity * dt, phase: 0, momentum: 2)
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        glide = timer
    }

    private func stopGlide() {
        guard let glide else { return }
        glide.invalidate()
        self.glide = nil
        postScroll(.zero, phase: 0, momentum: 3)
    }

    // MARK: Keyboard

    func type(_ text: String) {
        // One key event carries a short run of UTF-16; never split a character across two.
        var run: [UniChar] = []
        func flush() {
            guard !run.isEmpty else { return }
            for isDown in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: isDown)
                event?.flags = []
                event?.keyboardSetUnicodeString(stringLength: run.count, unicodeString: run)
                event?.post(tap: .cghidEventTap)
            }
            run = []
        }
        for character in text {
            if character.isNewline { flush(); press(kVK_Return); continue }
            let units = Array(character.utf16)
            if run.count + units.count > 16 { flush() }
            run += units
        }
        flush()
    }

    private func press(_ key: Int, _ modifiers: CGEventFlags = []) {
        for isDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: isDown) else { continue }
            // Arrow keys must keep the "function key" flags macOS gives them, or space switching ignores them.
            let builtIn = event.flags.intersection([.maskSecondaryFn, .maskNumericPad])
            event.flags = modifiers.union(builtIn)
            event.post(tap: .cghidEventTap)
        }
    }

    private func pressMediaKey(_ key: Int32) {
        for isDown in [true, false] {
            let state = isDown ? 0xA : 0xB
            NSEvent.otherEvent(
                with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(state << 8)),
                timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: Int(key) << 16 | state << 8, data2: -1
            )?.cgEvent?.post(tap: .cghidEventTap)
        }
    }

    private func openMissionControl(_ arguments: [String] = []) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = arguments
        configuration.createsNewApplicationInstance = !arguments.isEmpty
        NSWorkspace.shared.openApplication(
            at: URL(filePath: "/System/Applications/Mission Control.app"), configuration: configuration)
    }

    func perform(_ command: Command) {
        switch command {
        case .missionControl: openMissionControl()
        case .showDesktop: openMissionControl(["1"])
        case .previousSpace: press(kVK_LeftArrow, .maskControl)
        case .nextSpace: press(kVK_RightArrow, .maskControl)
        case .spotlight: press(kVK_Space, .maskCommand)
        case .screenshot: press(kVK_ANSI_4, [.maskCommand, .maskShift])
        case .lockScreen: press(kVK_ANSI_Q, [.maskCommand, .maskControl])
        case .copy: press(kVK_ANSI_C, .maskCommand)
        case .paste: press(kVK_ANSI_V, .maskCommand)
        case .cut: press(kVK_ANSI_X, .maskCommand)
        case .undo: press(kVK_ANSI_Z, .maskCommand)
        case .redo: press(kVK_ANSI_Z, [.maskCommand, .maskShift])
        case .selectAll: press(kVK_ANSI_A, .maskCommand)
        case .closeWindow: press(kVK_ANSI_W, .maskCommand)
        case .newTab: press(kVK_ANSI_T, .maskCommand)
        case .switchApp: press(kVK_Tab, .maskCommand)
        case .back: press(kVK_ANSI_LeftBracket, .maskCommand)
        case .forward: press(kVK_ANSI_RightBracket, .maskCommand)
        case .returnKey: press(kVK_Return)
        case .delete: press(kVK_Delete)
        case .escape: press(kVK_Escape)
        case .tab: press(kVK_Tab)
        case .space: press(kVK_Space)
        case .arrowLeft: press(kVK_LeftArrow)
        case .arrowRight: press(kVK_RightArrow)
        case .arrowUp: press(kVK_UpArrow)
        case .arrowDown: press(kVK_DownArrow)
        case .playPause: pressMediaKey(NX_KEYTYPE_PLAY)
        case .nextTrack: pressMediaKey(NX_KEYTYPE_NEXT)
        case .previousTrack: pressMediaKey(NX_KEYTYPE_PREVIOUS)
        case .volumeUp: pressMediaKey(NX_KEYTYPE_SOUND_UP)
        case .volumeDown: pressMediaKey(NX_KEYTYPE_SOUND_DOWN)
        case .mute: pressMediaKey(NX_KEYTYPE_MUTE)
        }
    }
}
