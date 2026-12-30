import Network
import simd
import XCTest
@testable import MouseCore

final class WireTests: XCTestCase {
    let samples: [Message] = [
        .hello(version: 1, name: "Phone 📱"), .welcome(version: 1, name: "Mac", canControl: true),
        .move(dx: 1.5, dy: -2), .scroll(dx: 0, dy: 9, phase: .ended),
        .button(.right, isDown: true, startsNewClick: false), .command(.mute), .text("héllo 👋"), .ping(7), .pong(.max),
        .awaitingApproval, .goodbye, .screenLocked(true), .screenLocked(false), .command(.lockScreen),
    ]

    func testRoundTripOneByteAtATime() throws {
        var decoder = MessageDecoder(), received: [Message] = []
        for byte in samples.reduce(Data(), { $0 + $1.encoded() }) { received += try decoder.append(Data([byte])) }
        XCTAssertEqual(received, samples)
    }

    func testRejectsBadInput() {
        var decoder = MessageDecoder()
        XCTAssertThrowsError(try decoder.append(Data([0xFF, 0xFF])))
        decoder = MessageDecoder()
        XCTAssertThrowsError(try decoder.append(Data([0, 2, 3, 0])))
        decoder = MessageDecoder()
        XCTAssertThrowsError(try decoder.append(Message.move(dx: .nan, dy: 0).encoded()))
    }

    func testSkipsUnknownMessages() throws {
        var decoder = MessageDecoder()
        XCTAssertEqual(try decoder.append(Data([0, 1, 200]) + Message.ping(1).encoded()), [.ping(1)])
    }

    func testLongTextIsSplitWithoutLoss() {
        let text = String(repeating: "👨‍👩‍👧é", count: 900)
        let joined = Message.textMessages(for: text).map { message -> String in
            XCTAssertLessThanOrEqual(message.encoded().count, Message.maxBodyLength)
            if case let .text(part) = message { return part } else { return "" }
        }.joined()
        XCTAssertEqual(joined, text)
    }

    func testPairingCode() {
        let pairing = Pairing.generate(name: "My Mac & more")
        XCTAssertEqual(Pairing(code: pairing.code), pairing)
        XCTAssertNil(Pairing(code: "https://example.com"))
        XCTAssertNil(Pairing(code: "imouse://pair?id=a&key=zz"))
    }
}

final class ConnectionTests: XCTestCase {
    private func listener(_ pairing: Pairing, onMessage: @escaping (Channel, Message) -> Void) throws -> (NWListener, () -> Void) {
        let listener = try NWListener(using: pairing.parameters())
        var channels: [Channel] = []
        listener.newConnectionHandler = { connection in
            let channel = Channel(connection)
            channel.onMessage = { [unowned channel] in onMessage(channel, $0) }
            channels.append(channel)
            channel.start()
        }
        let ready = expectation(description: "listening")
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        listener.start(queue: .main)
        wait(for: [ready], timeout: 5)
        return (listener, { channels.forEach { $0.cancel() }; listener.cancel() })
    }

    private func connect(_ pairing: Pairing, to listener: NWListener) -> Channel {
        Channel(NWConnection(host: "127.0.0.1", port: listener.port!, using: pairing.parameters()))
    }

    func testPairedDevicesTalkAndMovementIsNotLost() throws {
        let pairing = Pairing.generate(name: "Mac")
        let done = expectation(description: "done")
        var total: Float = 0
        let (server, stop) = try listener(pairing) { channel, message in
            if case let .move(dx, _) = message { total += dx }
            if case let .ping(token) = message { channel.send(.pong(token)) }
        }
        let client = connect(pairing, to: server)
        client.onReady = {
            for _ in 0..<500 { client.send(.move(dx: 1, dy: 0)) }
            client.send(.ping(9))
        }
        client.onMessage = { if $0 == .pong(9) { done.fulfill() } }
        client.start()
        wait(for: [done], timeout: 5)
        XCTAssertEqual(total, 500)
        client.cancel(); stop()
    }

    func testGoodbyeArrivesBeforeClosing() throws {
        let pairing = Pairing.generate(name: "Mac")
        let (server, stop) = try listener(pairing) { channel, _ in channel.dismiss() }
        let received = expectation(description: "goodbye")
        let client = connect(pairing, to: server)
        client.onReady = { client.send(.hello(version: 1, name: "")) }
        client.onMessage = { if $0 == .goodbye { received.fulfill() } }
        client.start()
        wait(for: [received], timeout: 5)
        client.cancel(); stop()
    }

    func testWrongKeyIsRefused() throws {
        let real = Pairing.generate(name: "Mac")
        let (server, stop) = try listener(real) { _, _ in XCTFail("An unpaired device got through") }
        let refused = expectation(description: "refused")
        refused.assertForOverFulfill = false
        let client = connect(Pairing(id: real.id, name: "", key: Data(repeating: 1, count: 32)), to: server)
        client.onReady = { XCTFail("Connected with the wrong key") }
        client.onWaiting = { _ in refused.fulfill() }
        client.onClose = { _ in refused.fulfill() }
        client.start()
        wait(for: [refused], timeout: 8)
        client.cancel(); stop()
    }
}

final class PointerTests: XCTestCase {
    func testClampKeepsCursorOnScreen() {
        let displays = [CGRect(x: 0, y: 0, width: 100, height: 100), CGRect(x: 100, y: 0, width: 200, height: 50)]
        XCTAssertEqual(clampToDisplays(CGPoint(x: 150, y: 20), displays), CGPoint(x: 150, y: 20))
        XCTAssertEqual(clampToDisplays(CGPoint(x: -5, y: 500), displays), CGPoint(x: 0, y: 99))
        XCTAssertEqual(clampToDisplays(CGPoint(x: 250, y: 70), displays), CGPoint(x: 250, y: 49))
    }

    func testClickCounting() {
        var counter = ClickCounter()
        func press(_ time: Double, _ x: CGFloat = 0, new: Bool = false) -> Int {
            counter.press(.left, at: CGPoint(x: x, y: 0), time: time, interval: 0.5, startsNew: new)
        }
        XCTAssertEqual([press(0), press(0.2), press(0.4), press(2), press(2.1, 50), press(2.2, 50, new: true)], [1, 2, 3, 1, 1, 1])
    }

    private func air(_ rotation: SIMD3<Float>, gravity: SIMD3<Float>) -> SIMD2<Float> {
        var pointer = AirPointer(), total = SIMD2<Float>.zero
        for _ in 0..<50 { total += pointer.update(rotation: rotation, gravity: gravity, dt: 0.01) }
        return total
    }

    func testAirDirections() {
        let flat = SIMD3<Float>(0, 0, -1)
        let right = air([0, 0, -1], gravity: flat), up = air([1, 0, 0], gravity: flat)
        XCTAssertGreaterThan(right.x, 300); XCTAssertEqual(right.y, 0, accuracy: 0.01)
        XCTAssertLessThan(up.y, -300); XCTAssertEqual(up.x, 0, accuracy: 0.01)
        // Held upright, turning right is a rotation about the phone's long axis.
        XCTAssertGreaterThan(air([0, -1, 0], gravity: [0, -1, 0]).x, 300)
        // Rolled onto its right side, "up" is a rotation about the phone's z axis.
        XCTAssertLessThan(air([0, 0, 1], gravity: [1, 0, 0]).y, -300)
        XCTAssertEqual(air([0.008, 0, 0.005], gravity: flat), .zero)
    }
}

final class TrackpadTests: XCTestCase {
    func testTapAndTwoFingerTap() {
        var pad = Trackpad()
        pad.began(1, at: [50, 50], time: 0)
        XCTAssertEqual(pad.ended(1, time: 0.1), [.click(.left)])
        pad.began(1, at: [50, 50], time: 1); pad.began(2, at: [90, 50], time: 1.02)
        XCTAssertEqual(pad.ended(1, time: 1.1), [])
        XCTAssertEqual(pad.ended(2, time: 1.12), [.click(.right)])
        pad.began(1, at: [50, 50], time: 2)
        XCTAssertEqual(pad.ended(1, time: 2.6), [], "A long press is not a click")
    }

    func testMoveDoesNotClick() {
        var pad = Trackpad()
        pad.began(1, at: [0, 0], time: 0)
        XCTAssertEqual(pad.moved(1, to: [2, 0], time: 0.01), [])
        XCTAssertEqual(pad.moved(1, to: [10, 0], time: 0.02).count, 1)
        XCTAssertEqual(pad.ended(1, time: 0.05), [])
    }

    func testTapThenDrag() {
        var pad = Trackpad()
        pad.began(1, at: [50, 50], time: 0); _ = pad.ended(1, time: 0.05)
        pad.began(1, at: [52, 50], time: 0.15)
        XCTAssertEqual(pad.moved(1, to: [80, 50], time: 0.2).first, .dragBegan)
        XCTAssertEqual(pad.ended(1, time: 2), [.dragEnded])
    }

    func testScrollFollowsFingersAndGlides() {
        var pad = Trackpad(), total: Float = 0, phases: [ScrollPhase] = []
        pad.began(1, at: [0, 0], time: 0); pad.began(2, at: [50, 0], time: 0)
        for step in 1...20 {
            for id in 1...2 {
                for case let .scroll(delta, phase) in pad.moved(id, to: [id == 1 ? 0 : 50, Float(step) * 10], time: Double(step) / 60) {
                    total += delta.y; phases.append(phase)
                }
            }
        }
        XCTAssertEqual(total, 200, accuracy: 12)
        XCTAssertEqual(phases.filter { $0 == .began }.count, 1)
        guard case let .scroll(velocity, .ended)? = pad.ended(1, time: 20.0 / 60 + 0.01).first else { return XCTFail() }
        XCTAssertEqual(velocity.y, 600, accuracy: 60)
        XCTAssertEqual(pad.moved(2, to: [90, 300], time: 0.4), [], "The leftover finger must not move the cursor")
        XCTAssertEqual(pad.ended(2, time: 0.5), [])
    }

    func testThreeFingerSwipe() {
        var pad = Trackpad(), actions: [Trackpad.Action] = []
        for id in 1...3 { pad.began(id, at: [Float(id) * 50 + 200, 0], time: 0) }
        for step in 1...10 { for id in 1...3 { actions += pad.moved(id, to: [Float(id) * 50 + 200 - Float(step) * 10, 0], time: Double(step) / 60) } }
        XCTAssertEqual(actions, [.command(.nextSpace)])
    }
}

final class DeskTrackerTests: XCTestCase {
    static let width = 720, height = 1280

    /// A dim ceiling with some soft lamps and edges, rendered as seen after shifting and turning the phone.
    private func frame(shift: SIMD2<Float> = .zero, angle: Float = 0, gain: Float = 1, noise: Float = 0, hand: Float? = nil, seed: UInt64 = 1) -> [UInt8] {
        var state = seed &* 0x9E3779B97F4A7C15 | 1
        let w = Self.width, h = Self.height, c = cos(-angle), s = sin(-angle)
        let blobs: [SIMD4<Float>] = [[-200, -400, 60, 70], [150, -250, 40, 50], [220, 300, 90, 60], [-120, 200, 30, 80], [30, 30, 25, 40], [-280, 520, 50, 60], [100, 560, 35, 70]]
        var out = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                // Shift is in tracker pixels, which are two camera pixels each.
                let px = Float(x) - Float(w - 1) / 2 - shift.x * 2, py = Float(y) - Float(h - 1) / 2 - shift.y * 2
                let u = c * px - s * py, v = s * px + c * py
                var value: Float = 70 + 0.02 * u
                for b in blobs {
                    let d = ((u - b.x) * (u - b.x) + (v - b.y) * (v - b.y)) / (b.z * b.z)
                    if d < 12 { value += b.w * exp(-d) }
                }
                for lamp in [SIMD2<Float>(-180, -300), [160, -60], [-60, 380]] { // square light panels
                    let edge = max(abs(u - lamp.x), abs(v - lamp.y)) - 70
                    value += 50 / (1 + exp(edge / 2))
                }
                value += 25 / (1 + exp(-(u + 0.4 * v - 90) / 3)) // where the ceiling meets a wall
                if let hand, abs(Float(x) - hand) < 90, y > 800 { value = 150 + 30 * sin(Float(y) / 9) }
                if noise > 0 {
                    state ^= state << 13; state ^= state >> 7; state ^= state << 17
                    value += (Float(state % 2001) / 1000 - 1) * noise
                }
                out[y * w + x] = UInt8(max(0, min(255, value * gain)))
            }
        }
        return out
    }

    private func run(_ tracker: DeskTracker, _ pixels: [UInt8]) -> DeskTracker.Result {
        tracker.process(luma: pixels, width: Self.width, height: Self.height, bytesPerRow: Self.width)
    }

    func testMeasuresSlideAcrossKeyframes() {
        let tracker = DeskTracker()
        var total = SIMD2<Float>.zero
        for step in 0...30 {
            let result = run(tracker, frame(shift: [Float(step) * 2.3, Float(step) * -1.1], noise: 4, seed: UInt64(step + 1)))
            XCTAssertEqual(result.status, .tracking)
            total += result.flow
        }
        XCTAssertEqual(total.x, 69, accuracy: 0.7)
        XCTAssertEqual(total.y, -33, accuracy: 0.7)
    }

    func testStaysPutWhenStill() {
        let tracker = DeskTracker()
        var slack = NoiseSlack.desk, total = SIMD2<Float>.zero
        for seed in 1...50 {
            let output = slack.apply(run(tracker, frame(noise: 5, seed: UInt64(seed))).flow)
            // The noise in the reference frame itself causes one small offset at the start. Creep would keep growing.
            if seed <= 10 { XCTAssertLessThan(simd_length(output), 0.1) } else { total += output }
        }
        XCTAssertLessThan(simd_length(total), 0.05, "More than about 2 points of creep")
    }

    func testIgnoresTurningAndBrightnessChange() {
        let tracker = DeskTracker()
        var total = SIMD2<Float>.zero
        for step in 0...10 { total += run(tracker, frame(angle: Float(step) * 0.01, gain: 1 + Float(step) * 0.005, noise: 2)).flow }
        XCTAssertLessThan(simd_length(total), 0.4)
    }

    func testIgnoresMovingHand() {
        let tracker = DeskTracker()
        var total = SIMD2<Float>.zero
        for step in 0...20 { total += run(tracker, frame(shift: [Float(step), 0], noise: 2, hand: 500 - Float(step) * 15)).flow }
        XCTAssertEqual(total.x, 20, accuracy: 1)
        XCTAssertEqual(total.y, 0, accuracy: 1)
    }

    func testReportsUnusableViews() {
        let count = Self.width * Self.height
        XCTAssertEqual(run(DeskTracker(), [UInt8](repeating: 2, count: count)).status, .tooDark)
        XCTAssertEqual(run(DeskTracker(), [UInt8](repeating: 180, count: count)).status, .tooPlain)
    }

    func testSpeed() {
        let tracker = DeskTracker(), frames = (0..<4).map { frame(shift: [Float($0), 0], noise: 3) }
        let start = Date()
        for i in 0..<100 { _ = run(tracker, frames[i % 4]) }
        print("Desk tracking: \(Date().timeIntervalSince(start) * 10) ms per frame")
    }

    func testCursorDirection() {
        XCTAssertEqual(cursorDirection(fromFrontCameraFlow: [1, 2]), [1, -2])
    }
}
