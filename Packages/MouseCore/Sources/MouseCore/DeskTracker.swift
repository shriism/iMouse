import Foundation
import simd

/// Works out how the phone slides across a desk by watching the ceiling through the front camera.
///
/// This is an optical mouse turned upside down. Each frame is aligned to a reference frame (a "keyframe") by
/// sparse Lucas-Kanade: a few thousand high-contrast points, matched coarse-to-fine, solving for shift, rotation
/// and brightness together. Comparing against a keyframe rather than the previous frame means the
/// cursor doesn't creep while the phone sits still. Not thread-safe: use from one queue.
public final class DeskTracker {
    public enum Status: Equatable, Sendable { case tracking, tooDark, tooPlain, lost }

    public struct Result: Sendable {
        /// Image movement since the last frame, in tracker pixels (image axes: x right, y down).
        public var flow: SIMD2<Float>
        public var status: Status
    }

    private struct Image {
        var width: Int, height: Int, pixels: [Float]
    }
    private struct Point { var x, y, gx, gy, value: Float }
    private struct Keyframe { var levels: [[Point]]; var status: Status }
    private struct Pose { var shift = SIMD2<Float>.zero; var angle: Float = 0 }

    /// Frames are shrunk to about this many pixels across the short side.
    private static let targetWidth = 360
    private static let levelCount = 4

    private var keyframe: Keyframe?
    private var pose = Pose()

    public init() {}

    /// Starts from a new keyframe on the next frame. Movement up to then is ignored.
    public func reset() { keyframe = nil }

    /// Factor between camera pixels and tracker pixels.
    public static func scale(forWidth width: Int) -> Int { max(1, width / targetWidth) }

    public func process(luma: UnsafePointer<UInt8>, width: Int, height: Int, bytesPerRow: Int) -> Result {
        let pyramid = Self.pyramid(luma, width, height, bytesPerRow)
        guard let key = keyframe else {
            return Result(flow: .zero, status: setKeyframe(pyramid))
        }
        guard key.status == .tracking, let next = align(key, pyramid) else {
            let status = setKeyframe(pyramid)
            return Result(flow: .zero, status: status == .tracking && key.status == .tracking ? .lost : status)
        }
        // Turning the phone on the spot swings the old shift around the image centre; that part isn't sliding.
        let flow = next.shift - Self.rotate(pose.shift, by: next.angle - pose.angle)
        pose = next
        if simd_length(next.shift) > Float(pyramid[0].width) * 0.12 || abs(next.angle) > 0.15 { setKeyframe(pyramid) }
        return Result(flow: flow, status: .tracking)
    }

    @discardableResult
    private func setKeyframe(_ pyramid: [Image]) -> Status {
        let top = pyramid[pyramid.count - 1]
        let brightness = top.pixels.reduce(0, +) / Float(top.pixels.count)
        let levels = pyramid.map(Self.selectPoints)
        let status: Status = brightness < 10 ? .tooDark : levels[0].count < 80 ? .tooPlain : .tracking
        keyframe = Keyframe(levels: levels, status: status)
        pose = Pose()
        return status
    }

    private static func rotate(_ v: SIMD2<Float>, by angle: Float) -> SIMD2<Float> {
        let c = cos(angle), s = sin(angle)
        return SIMD2(c * v.x - s * v.y, s * v.x + c * v.y)
    }

    // MARK: Images

    private static func pyramid(_ luma: UnsafePointer<UInt8>, _ width: Int, _ height: Int, _ stride: Int) -> [Image] {
        let factor = scale(forWidth: min(width, height))
        let w = width / factor, h = height / factor, norm = 1 / Float(factor * factor)
        let base = [Float](unsafeUninitializedCapacity: w * h) { out, count in
            for y in 0..<h {
                for x in 0..<w {
                    var sum = 0
                    for row in 0..<factor {
                        let line = luma + (y * factor + row) * stride + x * factor
                        for column in 0..<factor { sum += Int(line[column]) }
                    }
                    out[y * w + x] = Float(sum) * norm
                }
            }
            count = w * h
        }
        var levels = [Image(width: w, height: h, pixels: base)]
        while levels.count < levelCount, let last = levels.last, min(last.width, last.height) >= 32 {
            levels.append(half(last))
        }
        return levels
    }

    private static func half(_ image: Image) -> Image {
        let w = image.width / 2, h = image.height / 2
        let pixels = image.pixels.withUnsafeBufferPointer { input in
            [Float](unsafeUninitializedCapacity: w * h) { out, count in
                for y in 0..<h {
                    for x in 0..<w {
                        let i = 2 * y * image.width + 2 * x
                        out[y * w + x] = (input[i] + input[i + 1] + input[i + image.width] + input[i + image.width + 1]) / 4
                    }
                }
                count = w * h
            }
        }
        return Image(width: w, height: h, pixels: pixels)
    }

    /// Picks the strongest-contrast pixel in every cell of a grid, so points cover the whole view.
    private static func selectPoints(_ image: Image) -> [Point] {
        let w = image.width, h = image.height, cell = max(2, w / 36)
        let cx = Float(w - 1) / 2, cy = Float(h - 1) / 2
        var points: [Point] = []
        image.pixels.withUnsafeBufferPointer { p in
            for top in stride(from: 2, to: h - 2 - cell, by: cell) {
                for left in stride(from: 2, to: w - 2 - cell, by: cell) {
                    var best: Float = 2 * 2, found: Point?
                    for y in top..<top + cell {
                        for x in left..<left + cell {
                            let i = y * w + x
                            let gx = (p[i + 1] - p[i - 1]) / 2, gy = (p[i + w] - p[i - w]) / 2
                            let strength = gx * gx + gy * gy
                            if strength > best {
                                best = strength
                                found = Point(x: Float(x) - cx, y: Float(y) - cy, gx: gx, gy: gy, value: p[i])
                            }
                        }
                    }
                    if let found { points.append(found) }
                }
            }
        }
        return points
    }

    // MARK: Alignment

    private func align(_ key: Keyframe, _ pyramid: [Image]) -> Pose? {
        var pose = self.pose
        for level in pyramid.indices.reversed() {
            let scale = Float(1 << level)
            var local = Pose(shift: pose.shift / scale, angle: pose.angle)
            let isReliable = Self.refine(&local, key.levels[level], pyramid[level])
            if isReliable { pose = Pose(shift: local.shift * scale, angle: local.angle) } else if level == 0 { return nil }
        }
        return pose
    }

    private static func refine(_ pose: inout Pose, _ points: [Point], _ image: Image) -> Bool {
        guard points.count >= 40 else { return false }
        let w = image.width, h = image.height
        let cx = Float(w - 1) / 2, cy = Float(h - 1) / 2
        var tolerance: Float = 12, offset: Float = 0
        var used = 0, close = 0, xx: Float = 0, xy: Float = 0, yy: Float = 0

        for _ in 0..<12 {
            var hessian = simd_float4x4(0), gradient = SIMD4<Float>.zero
            var errorSum: Float = 0, offsetSum: Float = 0
            let c = cos(pose.angle), s = sin(pose.angle)
            (used, close, xx, xy, yy) = (0, 0, 0, 0, 0)

            image.pixels.withUnsafeBufferPointer { p in
                points.withUnsafeBufferPointer { points in
                    for point in points {
                        let x = c * point.x - s * point.y + pose.shift.x + cx
                        let y = s * point.x + c * point.y + pose.shift.y + cy
                        guard x >= 0, y >= 0, x < Float(w - 1), y < Float(h - 1) else { continue }
                        let ix = Int(x), iy = Int(y), fx = x - Float(ix), fy = y - Float(iy), i = iy * w + ix
                        let above = p[i] + (p[i + 1] - p[i]) * fx
                        let below = p[i + w] + (p[i + w + 1] - p[i + w]) * fx
                        let error = above + (below - above) * fy - point.value
                        let deviation = error - offset
                        // Points that disagree with the rest, such as a passing hand or head, lose their vote.
                        let ratio = deviation / tolerance
                        // Limiting strong contrast stops one vivid object from outvoting a soft ceiling.
                        let contrast = point.gx * point.gx + point.gy * point.gy
                        let weight = 1 / ((1 + ratio * ratio) * (1 + contrast / 16))
                        let j = SIMD4<Float>(point.gx, point.gy, point.gy * point.x - point.gx * point.y, 1)
                        let weighted = j * weight
                        hessian += simd_float4x4(weighted * j.x, weighted * j.y, weighted * j.z, weighted * j.w)
                        gradient += weighted * error
                        errorSum += min(abs(deviation), 40)
                        offsetSum += error
                        used += 1
                        if abs(deviation) < 15 { close += 1 }
                        xx += weighted.x * j.x; xy += weighted.x * j.y; yy += weighted.y * j.y
                    }
                }
            }
            guard used * 2 >= points.count else { return false }
            // The view must have contrast in both directions, or sliding along a lone edge would be invisible.
            let half = (xx + yy) / 2
            let weakest = half - sqrt(max(0, half * half - (xx * yy - xy * xy)))
            guard weakest / Float(used) > 0.08 else { return false }

            hessian += simd_float4x4(diagonal: SIMD4(1e-3, 1e-3, 1e-3, 1e-3))
            let step = hessian.inverse * gradient
            guard step.x.isFinite, step.y.isFinite, step.z.isFinite else { return false }
            pose.angle -= step.z
            pose.shift -= rotate(SIMD2(step.x, step.y), by: pose.angle)
            offset = step.w
            tolerance = max(2, 1.5 * errorSum / Float(used))
            if abs(step.x) < 0.002, abs(step.y) < 0.002, abs(step.z) < 0.00001 { break }
        }
        return Float(close) / Float(used) > 0.55
    }
}

/// Swallows sensor noise: output only moves once the input leaves a small circle around it.
public struct NoiseSlack {
    private var pending = SIMD2<Float>.zero
    private let radius: Float
    public init(radius: Float) { self.radius = radius }
    /// Roughly 0.4 mm of travel under a normal ceiling.
    public static let desk = NoiseSlack(radius: 0.1)
    public mutating func reset() { pending = .zero }

    public mutating func apply(_ delta: SIMD2<Float>) -> SIMD2<Float> {
        pending += delta
        let distance = simd_length(pending)
        guard distance > radius else { return .zero }
        let output = pending * ((distance - radius) / distance)
        pending -= output
        return output
    }
}

/// Image movement caused by the phone rocking (rad, device axes) rather than sliding.
/// Pressing the screen tips the phone on its camera bump, which would otherwise jerk the cursor.
public func rockingFlow(rotationX: Float, rotationY: Float, focalLength: Float) -> SIMD2<Float> {
    SIMD2(focalLength * rotationY, -focalLength * rotationX)
}

/// Converts front-camera image movement to cursor direction. The front camera looks out of the screen, so in an
/// upright, unmirrored image the ceiling moves right when the phone moves right, and down when it moves away from you.
public func cursorDirection(fromFrontCameraFlow flow: SIMD2<Float>) -> SIMD2<Float> { SIMD2(flow.x, -flow.y) }
