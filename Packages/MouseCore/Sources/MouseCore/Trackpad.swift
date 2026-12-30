import Foundation
import simd

/// Interprets raw touches as trackpad gestures. Contains no UIKit, so it can be tested directly.
///
/// One finger moves, a tap clicks, tap-then-drag drags. Two fingers scroll, a two-finger tap right-clicks.
/// Three-finger swipes switch spaces or open Mission Control.
public struct Trackpad {
    public enum Action: Equatable {
        case move(SIMD2<Float>, dt: Float)
        case scroll(SIMD2<Float>, ScrollPhase)
        case click(MouseButton)
        case dragBegan, dragEnded
        case command(Command)
    }

    private enum Gesture { case undecided, moving, dragging, scrolling, finished }

    private struct Touch { var start: SIMD2<Float>, position: SIMD2<Float>, time: Double }

    private static let slop: Float = 4
    private static let tapDuration = 0.25
    private static let tapGap = 0.25

    public var tapToClick = true
    private var touches: [Int: Touch] = [:]
    private var gesture = Gesture.undecided
    private var startTime = 0.0
    private var fingerCount = 0
    private var lastTap = (time: -Double.infinity, point: SIMD2<Float>.zero)
    private var mayDrag = false
    private var velocity = SIMD2<Float>.zero
    private var lastScrollTime = 0.0

    public init() {}

    public mutating func began(_ id: Int, at point: SIMD2<Float>, time: Double) {
        if touches.isEmpty {
            gesture = .undecided
            fingerCount = 0
            startTime = time
            mayDrag = tapToClick && time - lastTap.time < Self.tapGap && simd_distance(point, lastTap.point) < 40
        }
        touches[id] = Touch(start: point, position: point, time: time)
        fingerCount = max(fingerCount, touches.count)
        // Measure the gesture from the moment all of its fingers are down.
        if gesture == .undecided { for key in touches.keys { touches[key]!.start = touches[key]!.position } }
    }

    public mutating func moved(_ id: Int, to point: SIMD2<Float>, time: Double) -> [Action] {
        guard let old = touches[id] else { return [] }
        touches[id]!.position = point
        touches[id]!.time = time
        let delta = point - old.position
        let dt = Float(max(time - old.time, 0.001))

        switch gesture {
        case .undecided:
            let travel = point - old.start
            guard simd_length(travel) > Self.slop else { return [] }
            switch fingerCount {
            case 1:
                gesture = mayDrag ? .dragging : .moving
                let first = Action.move(travel * (1 - Self.slop / simd_length(travel)), dt: dt)
                return mayDrag ? [.dragBegan, first] : [first]
            case 2:
                gesture = .scrolling
                velocity = .zero
                lastScrollTime = time
                return [.scroll(.zero, .began)]
            default:
                let average = touches.values.reduce(SIMD2<Float>.zero) { $0 + $1.position - $1.start } / Float(touches.count)
                guard simd_length(average) > 40 else { return [] }
                gesture = .finished
                if abs(average.x) > abs(average.y) { return [.command(average.x < 0 ? .nextSpace : .previousSpace)] }
                return average.y < 0 ? [.command(.missionControl)] : []
            }
        case .moving, .dragging:
            return [.move(delta, dt: dt)]
        case .scrolling:
            // Each finger contributes its share, so two fingers moving together scroll at finger speed.
            let step = delta / Float(max(touches.count, 1))
            // Fingers report separately; estimate the speed of the pair from each finger's own speed.
            velocity += (delta / dt - velocity) * 0.25
            lastScrollTime = time
            return [.scroll(step, .changed)]
        case .finished:
            return []
        }
    }

    public mutating func ended(_ id: Int, time: Double, cancelled: Bool = false) -> [Action] {
        guard let touch = touches.removeValue(forKey: id) else { return [] }
        var actions: [Action] = []
        switch gesture {
        case .scrolling:
            // Holding still before lifting means "stop here", not "keep gliding".
            let glides = !cancelled && time - lastScrollTime < 0.06
            actions = [.scroll(glides ? velocity : .zero, .ended)]
            gesture = .finished
        case .dragging where touches.isEmpty:
            actions = [.dragEnded]
        case .undecided where touches.isEmpty:
            guard !cancelled, tapToClick, time - startTime < Self.tapDuration else { break }
            if fingerCount == 1 {
                lastTap = (time, touch.position)
                actions = [.click(.left)]
            } else if fingerCount == 2 {
                actions = [.click(.right)]
            }
        default: break
        }
        return actions
    }
}
