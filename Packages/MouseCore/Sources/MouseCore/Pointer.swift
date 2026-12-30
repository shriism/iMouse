import CoreGraphics
import Foundation
import simd

/// Slow movements get finer control, fast ones cover more distance.
public struct PointerAcceleration: Sendable {
    public var slowGain: Float, fastGain: Float
    /// Input speed, in units per second, halfway between the two gains.
    public var midSpeed: Float

    public init(slowGain: Float, fastGain: Float, midSpeed: Float) {
        self.slowGain = slowGain; self.fastGain = fastGain; self.midSpeed = midSpeed
    }

    public static let touch = PointerAcceleration(slowGain: 0.8, fastGain: 3.6, midSpeed: 700)
    public static let desk = PointerAcceleration(slowGain: 0.7, fastGain: 2.2, midSpeed: 1200)

    public func apply(_ delta: SIMD2<Float>, dt: Float) -> SIMD2<Float> {
        let speed = simd_length(delta) / max(dt, 0.001)
        return delta * (slowGain + (fastGain - slowGain) * speed / (speed + midSpeed))
    }
}

/// Keeps a cursor position on one of the attached displays.
public func clampToDisplays(_ point: CGPoint, _ displays: [CGRect]) -> CGPoint {
    let candidates = displays.filter { $0.width > 1 && $0.height > 1 }.map { frame in
        CGPoint(x: min(max(point.x, frame.minX), frame.maxX - 1), y: min(max(point.y, frame.minY), frame.maxY - 1))
    }
    return candidates.min { hypot($0.x - point.x, $0.y - point.y) < hypot($1.x - point.x, $1.y - point.y) } ?? point
}

/// Counts consecutive presses so that double and triple clicks work.
public struct ClickCounter {
    private var count = 0, lastTime = -Double.infinity, lastPoint = CGPoint.zero, lastButton: MouseButton?
    public init() {}

    public mutating func press(_ button: MouseButton, at point: CGPoint, time: Double, interval: Double, startsNew: Bool) -> Int {
        let continues = !startsNew && button == lastButton && time - lastTime <= interval
            && hypot(point.x - lastPoint.x, point.y - lastPoint.y) <= 5
        count = continues ? count + 1 : 1
        (lastTime, lastPoint, lastButton) = (time, point, button)
        return count
    }
}

/// Converts phone rotation into cursor movement for the point-and-tilt mode.
public struct AirPointer {
    private var smoothed = SIMD2<Float>.zero
    public init() {}
    public mutating func reset() { smoothed = .zero }

    /// - Parameters:
    ///   - rotation: rotation rate in rad/s, device axes (x right, y toward the top edge, z out of the screen).
    ///   - gravity: gravity in the same axes.
    /// - Returns: movement in points at normal sensitivity, y pointing down.
    public mutating func update(rotation: SIMD3<Float>, gravity: SIMD3<Float>, dt: Float) -> SIMD2<Float> {
        let gravityLength = simd_length(gravity)
        guard gravityLength > 0.1, dt > 0, dt < 0.2 else { return .zero }
        let up = -gravity / gravityLength
        // The horizontal axis to tilt around, regardless of how the wrist is rolled. Near upright, where the
        // top edge no longer points anywhere on the horizon, use the phone's own right side instead.
        var right = simd_cross(SIMD3<Float>(0, 1, 0), up)
        if simd_length(right) < 0.35 {
            let x = SIMD3<Float>(1, 0, 0)
            right = x - simd_dot(x, up) * up
        }
        right = simd_normalize(right)
        let rate = SIMD2<Float>(-simd_dot(rotation, up), -simd_dot(rotation, right))

        // Smooth hand tremor when slow, stay responsive when fast.
        let cutoff = 2.5 + 10 * simd_length(rate)
        smoothed += (rate - smoothed) * (1 - exp(-2 * .pi * cutoff * dt))
        let speed = simd_length(smoothed)
        let deadZone: Float = 0.012
        guard speed > deadZone else { return .zero }
        return smoothed * ((speed - deadZone) / speed) * dt * 1900
    }
}
