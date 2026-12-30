import AppKit
import MouseCore
import Network
import Observation

/// Advertises this Mac to the paired iPhone and carries out what it asks for.
@MainActor @Observable
final class MouseServer {
    private(set) var pairing: Pairing
    private(set) var phoneName: String?
    /// Name of the phone waiting for the user's approval.
    private(set) var requestName: String?
    private(set) var canControl = AXIsProcessTrusted()
    private(set) var problem: String?
    private(set) var hasPairedBefore = UserDefaults.standard.bool(forKey: "hasPaired")

    var isSetUp: Bool { hasPairedBefore && canControl }

    var statusText: String {
        if !canControl { return "Permission needed" }
        if phoneName != nil { return "Connected" }
        return problem ?? (hasPairedBefore ? "Not connected" : "Scan with your iPhone")
    }

    @ObservationIgnored private let input = InputInjector()
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var channel: Channel?
    /// Connections that haven't said hello yet.
    @ObservationIgnored private var arriving: [ObjectIdentifier: Channel] = [:]
    @ObservationIgnored private var lastHeard = Date()
    /// Connected and authenticated, but waiting for approval.
    @ObservationIgnored private var waiting: Channel?
    @ObservationIgnored private var waitingLastHeard = Date()
    /// Reconnecting before this doesn't need approval again, so switching apps on the phone isn't a nuisance.
    /// Never applies after a deliberate disconnect on either side.
    @ObservationIgnored private var approvedUntil = Date.distantPast
    @ObservationIgnored private var isLocked = false
    @ObservationIgnored private var awakeActivity: NSObjectProtocol?
    @ObservationIgnored private var keepsAwakeObserver: NSKeyValueObservation?

    init() {
        let name = Host.current().localizedName ?? "Mac"
        if let saved = Self.testPairing ?? PairingStore.load() {
            pairing = saved
        } else {
            pairing = .generate(name: name)
            PairingStore.save(pairing)
        }
        listen()
        watchLock()
        keepsAwakeObserver = UserDefaults.standard.observe(\.keepsMacAwake) { [weak self] _, _ in
            DispatchQueue.main.async { self?.updateAwake() }
        }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    private static var testPairing: Pairing? {
        #if DEBUG
        ProcessInfo.processInfo.environment["IMOUSE_PAIRING"].flatMap(Pairing.init(code:))
        #else
        nil
        #endif
    }

    // MARK: Listening

    private func listen() {
        listener?.stateUpdateHandler = nil
        listener?.cancel()
        do {
            let listener = try NWListener(using: pairing.parameters())
            listener.service = .init(name: pairing.id, type: Pairing.serviceType)
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated { self?.accept(connection) }
            }
            listener.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated {
                    switch state {
                    case .ready: self?.problem = nil
                    case .waiting: self?.problem = "Check Wi-Fi and Local Network"
                    case .failed: self?.retryListening()
                    default: break
                    }
                }
            }
            listener.start(queue: .main)
            self.listener = listener
        } catch {
            retryListening()
        }
    }

    private func retryListening() {
        problem = "Reconnecting…"
        listener = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.listener == nil else { return }
            self.listen()
        }
    }

    private func accept(_ connection: NWConnection) {
        guard arriving.count < 8 else { return connection.cancel() }
        let new = Channel(connection), id = ObjectIdentifier(new)
        arriving[id] = new
        new.onMessage = { [weak self, weak new] message in
            MainActor.assumeIsolated {
                guard let self, let new else { return }
                self.handle(message, from: new)
            }
        }
        new.onClose = { [weak self, weak new] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.arriving[id] = nil
                if let new, new === self.channel { self.dropPhone() }
                if let new, new === self.waiting { self.dropRequest() }
            }
        }
        new.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            self?.arriving.removeValue(forKey: id)?.cancel()
        }
    }

    // MARK: Messages

    private func handle(_ message: Message, from sender: Channel) {
        if case let .hello(_, name) = message {
            guard arriving.removeValue(forKey: ObjectIdentifier(sender)) != nil else { return }
            let name = name.isEmpty ? "iPhone" : name
            if UserDefaults.standard.asksBeforeConnecting, Date.now > approvedUntil {
                dropRequest()
                waiting = sender
                waitingLastHeard = .now
                requestName = name
                sender.send(.awaitingApproval)
            } else {
                connect(sender, name: name)
            }
            return
        }
        if sender === waiting, case let .ping(token) = message {
            waitingLastHeard = .now
            sender.send(.pong(token))
        }
        if sender === waiting, message == .goodbye { return dropRequest() }
        guard sender === channel else { return }
        lastHeard = .now
        switch message {
        case let .move(dx, dy): input.move(dx: CGFloat(dx), dy: CGFloat(dy))
        case let .scroll(dx, dy, phase): input.scroll(dx: Double(dx), dy: Double(dy), phase: phase)
        case let .button(button, isDown, startsNewClick): input.button(button, isDown: isDown, startsNewClick: startsNewClick)
        case let .command(command): input.perform(command)
        case let .text(text): input.type(text)
        case let .ping(token): sender.send(.pong(token))
        case .goodbye:
            dropPhone()
            approvedUntil = .distantPast
        case .hello, .welcome, .pong, .awaitingApproval, .screenLocked: break
        }
    }

    private func connect(_ new: Channel, name: String) {
        dropPhone()
        channel = new
        lastHeard = .now
        phoneName = name
        if !hasPairedBefore {
            hasPairedBefore = true
            UserDefaults.standard.set(true, forKey: "hasPaired")
        }
        updateAwake()
        welcome()
    }

    private func welcome() {
        channel?.send(.welcome(version: Message.protocolVersion, name: Host.current().localizedName ?? pairing.name, canControl: canControl))
        channel?.send(.screenLocked(isLocked))
    }

    private func watchLock() {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        isLocked = session?["CGSSessionScreenIsLocked"] as? Bool ?? false
        for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            DistributedNotificationCenter.default().addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isLocked = locked
                    self?.channel?.send(.screenLocked(locked))
                }
            }
        }
    }

    private func dropPhone() {
        guard channel != nil else { return }
        approvedUntil = .now + 60
        channel?.cancel()
        channel = nil
        phoneName = nil
        input.releaseEverything() // Never leave a button held down after the phone disappears.
        updateAwake()
    }

    private func dropRequest() {
        waiting?.cancel()
        waiting = nil
        requestName = nil
    }

    private func updateAwake() {
        let shouldStayAwake = channel != nil && UserDefaults.standard.keepsMacAwake
        if shouldStayAwake, awakeActivity == nil {
            awakeActivity = ProcessInfo.processInfo.beginActivity(
                options: [.idleDisplaySleepDisabled, .idleSystemSleepDisabled], reason: "Controlled by iPhone")
        } else if !shouldStayAwake, let activity = awakeActivity {
            ProcessInfo.processInfo.endActivity(activity)
            awakeActivity = nil
        }
    }

    private func tick() {
        let trusted = AXIsProcessTrusted()
        if trusted != canControl {
            canControl = trusted
            welcome()
        }
        // The phone pings every second.
        if channel != nil, Date.now.timeIntervalSince(lastHeard) > 4 { dropPhone() }
        if waiting != nil, Date.now.timeIntervalSince(waitingLastHeard) > 4 { dropRequest() }
    }

    // MARK: Actions

    func approveRequest() {
        guard let phone = waiting, let name = requestName else { return }
        waiting = nil // Hand it over before clearing, so it isn't closed.
        requestName = nil
        connect(phone, name: name)
    }

    func declineRequest() {
        waiting?.dismiss()
        dropRequest()
    }

    /// The phone stays disconnected until its user reconnects.
    func disconnect() {
        channel?.dismiss()
        dropPhone()
        approvedUntil = .distantPast
    }

    /// Makes a new secret, so every phone paired before stops working.
    func resetPairing() {
        disconnect()
        declineRequest()
        arriving.values.forEach { $0.cancel() }
        arriving = [:]
        pairing = .generate(name: Host.current().localizedName ?? "Mac")
        PairingStore.save(pairing)
        hasPairedBefore = false
        UserDefaults.standard.set(false, forKey: "hasPaired")
        listen()
    }

    func requestPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }
}

extension UserDefaults {
    // Named after their keys, which key-value observing requires.
    @objc dynamic var hidesMenuBarIcon: Bool { bool(forKey: "hidesMenuBarIcon") }
    @objc dynamic var asksBeforeConnecting: Bool { bool(forKey: "asksBeforeConnecting") }
    @objc dynamic var keepsMacAwake: Bool { bool(forKey: "keepsMacAwake") }
}
