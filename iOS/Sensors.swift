import AVFoundation
import CoreMotion
import MouseCore
import Observation
import simd

/// Point-and-tilt movement from the gyroscope.
@MainActor
final class AirSensor {
    var onMove: ((SIMD2<Float>) -> Void)?
    private let motion = CMMotionManager()
    private var pointer = AirPointer()
    private var lastTime: TimeInterval?

    func start() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        reset()
        motion.deviceMotionUpdateInterval = 1 / 100
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let data else { return }
            MainActor.assumeIsolated { self?.update(data) }
        }
    }

    func stop() { motion.stopDeviceMotionUpdates() }
    func reset() { pointer.reset(); lastTime = nil }

    private func update(_ data: CMDeviceMotion) {
        defer { lastTime = data.timestamp }
        guard let lastTime else { return }
        let rate = data.rotationRate, gravity = data.gravity
        let delta = pointer.update(
            rotation: SIMD3(Float(rate.x), Float(rate.y), Float(rate.z)),
            gravity: SIMD3(Float(gravity.x), Float(gravity.y), Float(gravity.z)),
            dt: Float(data.timestamp - lastTime))
        if delta != .zero { onMove?(delta) }
    }
}

/// Slide-on-the-desk movement from the front camera watching the ceiling. See `DeskTracker`.
@MainActor @Observable
final class DeskSensor {
    enum Status: Equatable { case starting, tracking, lifted, tooDark, tooPlain, noPermission, unavailable }

    private(set) var status = Status.starting
    @ObservationIgnored var onMove: ((SIMD2<Float>) -> Void)?
    @ObservationIgnored private let worker = DeskWorker()
    @ObservationIgnored private var isRunning = false

    init() {
        worker.onUpdate = { [weak self] delta, status in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.isRunning else { return }
                    if self.status != status { self.status = status }
                    if delta != .zero { self.onMove?(delta) }
                }
            }
        }
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        status = .starting
        Task {
            guard await AVCaptureDevice.requestAccess(for: .video) else { status = .noPermission; return }
            guard isRunning else { return }
            worker.start()
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        worker.stop()
    }

    func reset() { worker.reset() }
}

/// Camera and gyro work, all on one background queue.
private final class DeskWorker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    var onUpdate: ((SIMD2<Float>, DeskSensor.Status) -> Void)?

    private let queue = DispatchQueue(label: "desk-tracking", qos: .userInteractive)
    private let session = AVCaptureSession()
    private let motion = CMMotionManager()
    private let motionQueue = OperationQueue()
    private let tracker = DeskTracker()
    private var slack = NoiseSlack.desk
    private var isConfigured = false
    private var focalLength: Float = 480
    private var lastFrameTime = 0.0
    private var liftedUntil = 0.0

    private struct Rotation { var time: Double, x: Float, y: Float }
    private var rotations: [Rotation] = []

    /// Points of cursor travel per tracker pixel, before acceleration.
    private static let gain: Float = 60

    override init() {
        super.init()
        motionQueue.underlyingQueue = queue
    }

    func start() {
        queue.async { [self] in
            if !isConfigured { isConfigured = configure() }
            guard isConfigured else { onUpdate?(.zero, .unavailable); return }
            restart()
            motion.deviceMotionUpdateInterval = 1 / 200
            motion.startDeviceMotionUpdates(to: motionQueue) { [weak self] data, _ in
                guard let self, let data else { return }
                self.rotations.append(Rotation(time: data.timestamp, x: Float(data.rotationRate.x), y: Float(data.rotationRate.y)))
                if self.rotations.count > 100 { self.rotations.removeFirst(50) }
            }
            session.startRunning()
        }
    }

    func stop() {
        queue.async { [self] in
            session.stopRunning()
            motion.stopDeviceMotionUpdates()
        }
    }

    func reset() { queue.async { self.restart() } }

    private func restart() {
        tracker.reset()
        slack.reset()
        lastFrameTime = 0
    }

    private func configure() -> Bool {
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
              let input = try? AVCaptureDeviceInput(device: camera) else { return false }
        // 720p at 60 fps: more pixels wouldn't help, more frames means less delay.
        func size(_ format: AVCaptureDevice.Format) -> CMVideoDimensions { CMVideoFormatDescriptionGetDimensions(format.formatDescription) }
        func rate(_ format: AVCaptureDevice.Format) -> Double { min(60, format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0) }
        let formats = camera.formats.filter {
            size($0).height >= 720 && CMFormatDescriptionGetMediaSubType($0.formatDescription) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        }
        guard let format = formats.max(by: { (rate($0), -size($0).height, -size($0).width) < (rate($1), -size($1).height, -size($1).width) }) else { return false }

        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)

        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(input), session.canAddOutput(output) else { return false }
        session.sessionPreset = .inputPriority
        session.addInput(input)
        session.addOutput(output)
        do {
            try camera.lockForConfiguration()
            camera.activeFormat = format
            let duration = CMTime(value: 1, timescale: CMTimeScale(rate(format)))
            camera.activeVideoMinFrameDuration = duration
            camera.activeVideoMaxFrameDuration = duration
            if camera.isLockingFocusWithCustomLensPositionSupported { camera.setFocusModeLocked(lensPosition: 1) } // far away
            camera.unlockForConfiguration()
        } catch { return false }

        // Upright and unmirrored, as `cursorDirection` expects.
        guard let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(90) else { return false }
        connection.videoRotationAngle = 90
        connection.automaticallyAdjustsVideoMirroring = false
        connection.isVideoMirrored = false
        connection.preferredVideoStabilizationMode = .off

        let long = Float(max(size(format).width, size(format).height)), short = Int(min(size(format).width, size(format).height))
        focalLength = long / 2 / tan(format.videoFieldOfView * .pi / 360) / Float(DeskTracker.scale(forWidth: short))
        return true
    }

    func captureOutput(_: AVCaptureOutput, didOutput sample: CMSampleBuffer, from _: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        let dt = Float(time - lastFrameTime)
        let recent = rotations.filter { $0.time > lastFrameTime && $0.time <= time }
        lastFrameTime = time

        // Sliding keeps the phone flat. If it tips quickly, it's being picked up to reposition it.
        if recent.contains(where: { hypot($0.x, $0.y) > 0.5 }) { liftedUntil = time + 0.12 }
        guard time > liftedUntil else {
            tracker.reset()
            slack.reset()
            onUpdate?(.zero, .lifted)
            return
        }

        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return }
        let result = tracker.process(
            luma: base.assumingMemoryBound(to: UInt8.self),
            width: CVPixelBufferGetWidthOfPlane(buffer, 0), height: CVPixelBufferGetHeightOfPlane(buffer, 0),
            bytesPerRow: CVPixelBufferGetBytesPerRowOfPlane(buffer, 0))

        switch result.status {
        case .tooDark: onUpdate?(.zero, .tooDark)
        case .tooPlain: onUpdate?(.zero, .tooPlain)
        case .lost: onUpdate?(.zero, .tracking)
        case .tracking:
            guard dt > 0, dt < 0.2 else { return }
            // Remove small rocking, such as from pressing a button. Slower readings are just gyro noise.
            var angle = SIMD2<Float>.zero
            for r in recent where hypot(r.x, r.y) > 0.015 { angle += SIMD2(r.x, r.y) * dt / Float(recent.count) }
            let flow = result.flow - rockingFlow(rotationX: angle.x, rotationY: angle.y, focalLength: focalLength)
            let delta = cursorDirection(fromFrontCameraFlow: slack.apply(flow)) * Self.gain
            onUpdate?(delta == .zero ? .zero : PointerAcceleration.desk.apply(delta, dt: dt), .tracking)
        }
    }
}
