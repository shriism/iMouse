import MouseCore
import Observation
import UIKit

enum Mode: String, CaseIterable, Identifiable {
    case touch, air, desk
    var id: Self { self }
    var title: String {
        switch self {
        case .touch: "Touchpad"
        case .air: "Air"
        case .desk: "Desk"
        }
    }
}

@MainActor @Observable
final class AppModel {
    let link = MacLink()
    let desk = DeskSensor()
    @ObservationIgnored private let air = AirSensor()

    var mode: Mode { didSet { save(mode.rawValue, "mode"); isPaused = false; updateSensors() } }
    /// 1 is normal speed.
    var sensitivity: [Mode: Double] { didSet { for (mode, value) in sensitivity { save(value, "sensitivity.\(mode.rawValue)") } } }
    var scrollSpeed: Double { didSet { save(scrollSpeed, "scrollSpeed") } }
    var naturalScrolling: Bool { didSet { save(naturalScrolling, "naturalScrolling") } }
    var tapToClick: Bool { didSet { save(tapToClick, "tapToClick") } }
    var haptics: Bool { didSet { save(haptics, "haptics") } }
    /// Lets the phone move without moving the cursor.
    private(set) var isPaused = false {
        didSet {
            guard isPaused != oldValue else { return }
            air.reset()
            updateSensors()
        }
    }

    @ObservationIgnored private let impact = UIImpactFeedbackGenerator(style: .rigid)
    @ObservationIgnored private var isActive = false
    @ObservationIgnored private var steadyUntil = 0.0

    init() {
        let store = UserDefaults.standard
        mode = store.string(forKey: "mode").flatMap(Mode.init) ?? .touch
        sensitivity = Dictionary(uniqueKeysWithValues: Mode.allCases.map {
            ($0, store.object(forKey: "sensitivity.\($0.rawValue)") as? Double ?? 1)
        })
        scrollSpeed = store.object(forKey: "scrollSpeed") as? Double ?? 1
        naturalScrolling = store.object(forKey: "naturalScrolling") as? Bool ?? true
        tapToClick = store.object(forKey: "tapToClick") as? Bool ?? true
        haptics = store.object(forKey: "haptics") as? Bool ?? true

        air.onMove = { [weak self] in self?.sensorMoved($0, in: .air) }
        desk.onMove = { [weak self] in self?.sensorMoved($0, in: .desk) }
    }

    private func save(_ value: Any, _ key: String) { UserDefaults.standard.set(value, forKey: key) }

    func setActive(_ active: Bool) {
        isActive = active
        if mode == .air { isPaused = false }
        link.setActive(active)
        updateSensors()
    }

    /// Runs the camera, the gyroscope and the screen only while there's a Mac to control.
    func updateSensors() {
        let runs = isActive && link.isOn && link.pairing != nil
        UIApplication.shared.isIdleTimerDisabled = runs
        runs && mode == .air ? air.start() : air.stop()
        runs && mode == .desk && !isPaused ? desk.start() : desk.stop()
    }

    /// Air pauses while the pad is held. Desk switches between pause and play with each tap.
    func pausePad(isDown: Bool) {
        if mode == .desk {
            guard isDown else { return }
            isPaused.toggle()
            tick()
        } else {
            isPaused = isDown
        }
    }

    // MARK: Actions

    private func sensorMoved(_ delta: SIMD2<Float>, in source: Mode) {
        // Pressing a button nudges the phone; hold the cursor still so the click lands where it was aimed.
        guard mode == source, !isPaused, CACurrentMediaTime() > steadyUntil else { return }
        move(delta)
    }

    private func move(_ delta: SIMD2<Float>) {
        let scaled = delta * Float(sensitivity[mode] ?? 1)
        link.send(.move(dx: scaled.x, dy: scaled.y))
    }

    func button(_ button: MouseButton, isDown: Bool, startsNewClick: Bool = false) {
        steadyUntil = CACurrentMediaTime() + (isDown ? 0.15 : 0.08)
        link.send(.button(button, isDown: isDown, startsNewClick: startsNewClick))
        if isDown { tick() }
    }

    func scroll(_ delta: SIMD2<Float>, _ phase: ScrollPhase) {
        let scaled = delta * Float(scrollSpeed) * (naturalScrolling ? 1.4 : -1.4)
        link.send(.scroll(dx: scaled.x, dy: scaled.y, phase: phase))
    }

    func command(_ command: Command) {
        link.send(.command(command))
        tick()
    }

    func type(_ text: String) { Message.textMessages(for: text).forEach(link.send) }

    func perform(_ action: Trackpad.Action) {
        switch action {
        case let .move(delta, dt): move(PointerAcceleration.touch.apply(delta, dt: dt))
        case let .scroll(delta, phase): scroll(delta, phase)
        case let .click(button):
            self.button(button, isDown: true)
            self.button(button, isDown: false)
        case .dragBegan: button(.left, isDown: true, startsNewClick: true)
        case .dragEnded: button(.left, isDown: false)
        case let .command(command): self.command(command)
        }
    }

    private func tick() {
        guard haptics else { return }
        impact.impactOccurred()
        impact.prepare()
    }
}
