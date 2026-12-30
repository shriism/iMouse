import AppKit
import MouseCore
import Network
import Observation

/// Advertises this Mac to the paired iPhone and carries out what it asks for.
@MainActor @Observable
final class MouseServer {
    private(set) var pairing: Pairing
    private(set) var phoneName: String?
    private(set) var canControl = AXIsProcessTrusted()
    private(set) var problem: String?
    private(set) var hasPairedBefore = UserDefaults.standard.bool(forKey: "hasPaired")

    var isSetUp: Bool { hasPairedBefore && canControl }

    var statusText: String {
        if !canControl { return "Needs Accessibility permission" }
        if let phoneName { return "Connected to \(phoneName)" }
        return problem ?? "Waiting for your iPhone"
    }

    @ObservationIgnored private let input = InputInjector()
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var channel: Channel?
    /// Connections that haven't said hello yet.
    @ObservationIgnored private var arriving: [ObjectIdentifier: Channel] = [:]
    @ObservationIgnored private var lastHeard = Date()

    init() {
        let name = Host.current().localizedName ?? "Mac"
        if let saved = Self.testPairing ?? PairingStore.load() {
            pairing = saved
        } else {
            pairing = .generate(name: name)
            PairingStore.save(pairing)
        }
        listen()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    private static var testPairing: Pairing? {
        #if DEBUG
        ProcessInfo.processInfo.environment["IPHONEMOUSE_PAIRING"].flatMap(Pairing.init(code:))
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
                    case .waiting: self?.problem = "Wi-Fi is off or Local Network access is blocked"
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
        problem = "Can't be found by your iPhone right now. Retrying…"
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
            arriving[ObjectIdentifier(sender)] = nil
            if channel !== sender { dropPhone() }
            channel = sender
            lastHeard = .now
            phoneName = name.isEmpty ? "iPhone" : name
            if !hasPairedBefore {
                hasPairedBefore = true
                UserDefaults.standard.set(true, forKey: "hasPaired")
            }
            welcome()
            return
        }
        guard sender === channel else { return }
        lastHeard = .now
        switch message {
        case let .move(dx, dy): input.move(dx: CGFloat(dx), dy: CGFloat(dy))
        case let .scroll(dx, dy, phase): input.scroll(dx: Double(dx), dy: Double(dy), phase: phase)
        case let .button(button, isDown, startsNewClick): input.button(button, isDown: isDown, startsNewClick: startsNewClick)
        case let .command(command): input.perform(command)
        case let .text(text): input.type(text)
        case let .ping(token): sender.send(.pong(token))
        case .hello, .welcome, .pong: break
        }
    }

    private func welcome() {
        channel?.send(.welcome(version: Message.protocolVersion, name: Host.current().localizedName ?? pairing.name, canControl: canControl))
    }

    private func dropPhone() {
        channel?.cancel()
        channel = nil
        phoneName = nil
        input.releaseEverything() // Never leave a button held down after the phone disappears.
    }

    private func tick() {
        let trusted = AXIsProcessTrusted()
        if trusted != canControl {
            canControl = trusted
            welcome()
        }
        // The phone pings every second.
        if channel != nil, Date.now.timeIntervalSince(lastHeard) > 4 { dropPhone() }
    }

    // MARK: Actions

    func disconnect() { dropPhone() }

    /// Makes a new secret, so every phone paired before stops working.
    func resetPairing() {
        dropPhone()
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
