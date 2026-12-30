import MouseCore
import SwiftUI
import UIKit

/// The touchpad surface.
struct TouchpadArea: UIViewRepresentable {
    let tapToClick: Bool
    let onAction: (Trackpad.Action) -> Void

    func makeUIView(context: Context) -> TouchpadUIView { TouchpadUIView() }
    func updateUIView(_ view: TouchpadUIView, context: Context) {
        view.trackpad.tapToClick = tapToClick
        view.onAction = onAction
    }
}

final class TouchpadUIView: UIView {
    var trackpad = Trackpad()
    var onAction: ((Trackpad.Action) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        isAccessibilityElement = true
        accessibilityLabel = "Touchpad"
        accessibilityTraits = .allowsDirectInteraction
    }
    required init?(coder: NSCoder) { fatalError("Not used") }

    private func point(_ touch: UITouch) -> SIMD2<Float> {
        let point = touch.location(in: nil)
        return SIMD2(Float(point.x), Float(point.y))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { trackpad.began(touch.hash, at: point(touch), time: touch.timestamp) }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { trackpad.moved(touch.hash, to: point(touch), time: touch.timestamp).forEach { onAction?($0) } }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { finish(touches, cancelled: false) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { finish(touches, cancelled: true) }

    private func finish(_ touches: Set<UITouch>, cancelled: Bool) {
        for touch in touches { trackpad.ended(touch.hash, time: touch.timestamp, cancelled: cancelled).forEach { onAction?($0) } }
    }
}

/// Reports press and release at once, and works while other areas are being touched. SwiftUI buttons do neither.
struct PressArea: UIViewRepresentable {
    let label: String
    let onChange: (Bool) -> Void

    func makeUIView(context: Context) -> PressUIView { PressUIView() }
    func updateUIView(_ view: PressUIView, context: Context) {
        view.onChange = onChange
        view.accessibilityLabel = label
    }
    static func dismantleUIView(_ view: PressUIView, coordinator: ()) { view.release() }
}

final class PressUIView: UIView {
    var onChange: ((Bool) -> Void)?
    private var isPressed = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }
    required init?(coder: NSCoder) { fatalError("Not used") }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard !isPressed else { return }
        isPressed = true
        onChange?(true)
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { release() }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { release() }

    override func accessibilityActivate() -> Bool {
        onChange?(true)
        onChange?(false)
        return true
    }

    func release() {
        guard isPressed else { return }
        isPressed = false
        onChange?(false)
    }
}

/// The strip between the buttons: drag to scroll, tap to middle-click.
struct WheelArea: UIViewRepresentable {
    let onScroll: (SIMD2<Float>, MouseCore.ScrollPhase) -> Void
    let onTap: () -> Void

    func makeUIView(context: Context) -> WheelUIView { WheelUIView() }
    func updateUIView(_ view: WheelUIView, context: Context) {
        view.onScroll = onScroll
        view.onTap = onTap
    }
}

final class WheelUIView: UIView {
    var onScroll: ((SIMD2<Float>, MouseCore.ScrollPhase) -> Void)?
    var onTap: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityLabel = "Scroll wheel"
        accessibilityTraits = .allowsDirectInteraction
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(pan)))
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap)))
    }
    required init?(coder: NSCoder) { fatalError("Not used") }

    @objc private func tap() { onTap?() }
    @objc private func pan(_ gesture: UIPanGestureRecognizer) {
        // The strip is short, so each swipe covers more distance than on the touchpad.
        let boost: Float = 1.8
        switch gesture.state {
        case .began: onScroll?(.zero, .began)
        case .changed:
            onScroll?(SIMD2(0, Float(gesture.translation(in: self).y) * boost), .changed)
            gesture.setTranslation(.zero, in: self)
        case .ended: onScroll?(SIMD2(0, Float(gesture.velocity(in: self).y) * boost), .ended)
        case .cancelled, .failed: onScroll?(.zero, .ended)
        default: break
        }
    }
}

/// Brings up the iPhone keyboard and forwards each keystroke instead of collecting text.
struct KeyCapture: UIViewRepresentable {
    let onText: (String) -> Void
    let onDelete: () -> Void

    func makeUIView(context: Context) -> KeyCaptureView {
        let view = KeyCaptureView()
        DispatchQueue.main.async { view.becomeFirstResponder() }
        return view
    }
    func updateUIView(_ view: KeyCaptureView, context: Context) {
        view.onText = onText
        view.onDelete = onDelete
    }
}

final class KeyCaptureView: UIView, UIKeyInput {
    var onText: ((String) -> Void)?
    var onDelete: (() -> Void)?
    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no

    override var canBecomeFirstResponder: Bool { true }
    var hasText: Bool { true }
    func insertText(_ text: String) { onText?(text) }
    func deleteBackward() { onDelete?() }
}
