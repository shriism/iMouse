import MouseCore
import Network
import Observation
import UIKit

/// The connection to the paired Mac. Keeps retrying while the app is on screen, unless switched off.
@MainActor @Observable
final class MacLink {
    enum Status: Equatable { case off, searching, needsApproval, connected, needsPermission, needsUpdate }

    private(set) var pairing: Pairing?
    private(set) var status = Status.searching
    private(set) var isMacLocked = false
    /// Whether the user wants to be connected.
    private(set) var isOn: Bool
    var connectsOnOpen: Bool { didSet { UserDefaults.standard.set(connectsOnOpen, forKey: "connectsOnOpen") } }
    private(set) var macName: String
    private(set) var localNetworkDenied = false

    @ObservationIgnored private var channel: Channel?
    @ObservationIgnored private var isActive = false
    /// The Mac has replied, even if only to say it's asking for approval.
    @ObservationIgnored private var isAnswered = false
    @ObservationIgnored private var attemptStart = Date()
    @ObservationIgnored private var lastHeard = Date()
    @ObservationIgnored private var pingToken: UInt32 = 0
    @ObservationIgnored private var timer: Timer?

    init() {
        #if DEBUG
        let test = ProcessInfo.processInfo.environment["IMOUSE_PAIRING"].flatMap(Pairing.init(code:))
        #else
        let test: Pairing? = nil
        #endif
        let saved = test ?? PairingStore.load()
        pairing = saved
        macName = saved?.name ?? "Mac"
        let connects = UserDefaults.standard.object(forKey: "connectsOnOpen") as? Bool ?? true
        connectsOnOpen = connects
        isOn = connects
        status = connects ? .searching : .off
    }

    func pair(_ new: Pairing) {
        PairingStore.save(new)
        pairing = new
        macName = new.name
        setOn(true)
    }

    func forget() {
        channel?.dismiss()
        disconnect()
        PairingStore.delete()
        pairing = nil
    }

    func setOn(_ on: Bool) {
        isOn = on
        if on, isActive {
            connect()
        } else {
            channel?.dismiss() // Tells the Mac this was deliberate, so it asks again next time.
            disconnect()
        }
    }

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        timer?.invalidate()
        guard active else { return disconnect() }
        connect()
        timer = .scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func send(_ message: Message) {
        guard status == .connected else { return }
        channel?.send(message)
    }

    private func disconnect() {
        channel?.cancel()
        channel = nil
        isAnswered = false
        isMacLocked = false
        status = isOn ? .searching : .off
    }

    private func connect() {
        disconnect()
        guard isOn, let pairing else { return }
        attemptStart = .now
        let new = Channel(NWConnection(to: pairing.endpoint, using: pairing.parameters()))
        channel = new
        new.onReady = { [weak self, weak new] in
            MainActor.assumeIsolated {
                self?.localNetworkDenied = false
                self?.lastHeard = .now
                new?.send(.hello(version: Message.protocolVersion, name: UIDevice.current.name))
            }
        }
        new.onMessage = { [weak self] message in MainActor.assumeIsolated { self?.handle(message) } }
        new.onWaiting = { [weak self] error in
            MainActor.assumeIsolated {
                // kDNSServiceErr_PolicyDenied: the user turned off Local Network access.
                if case let .dns(code) = error { self?.localNetworkDenied = code == -65570 }
            }
        }
        new.onClose = { [weak self] _ in MainActor.assumeIsolated { self?.disconnect() } }
        new.start()
    }

    private func handle(_ message: Message) {
        lastHeard = .now
        switch message {
        case let .welcome(version, name, canControl):
            isAnswered = true
            macName = name
            status = version != Message.protocolVersion ? .needsUpdate : canControl ? .connected : .needsPermission
        case .awaitingApproval:
            isAnswered = true
            status = .needsApproval
        case .goodbye: setOn(false)
        case let .screenLocked(isLocked): isMacLocked = isLocked
        default: break
        }
    }

    private func tick() {
        guard isOn, pairing != nil else { return }
        if isAnswered {
            if Date.now.timeIntervalSince(lastHeard) > 4 { return connect() }
            pingToken &+= 1
            channel?.send(.ping(pingToken))
        } else if channel == nil || Date.now.timeIntervalSince(attemptStart) > 8 {
            connect()
        }
    }
}
