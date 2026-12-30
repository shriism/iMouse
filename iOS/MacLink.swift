import MouseCore
import Network
import Observation
import UIKit

/// The connection to the paired Mac. Keeps retrying while the app is on screen.
@MainActor @Observable
final class MacLink {
    enum Status: Equatable { case searching, connected, needsPermission, needsUpdate }

    private(set) var pairing: Pairing?
    private(set) var status = Status.searching
    private(set) var macName: String
    /// Round trip in milliseconds.
    private(set) var latency: Int?
    private(set) var localNetworkDenied = false
    /// True once searching has taken long enough to be worth explaining.
    private(set) var isSlowToConnect = false

    @ObservationIgnored private var channel: Channel?
    @ObservationIgnored private var isActive = false
    @ObservationIgnored private var isWelcomed = false
    @ObservationIgnored private var attemptStart = Date()
    @ObservationIgnored private var searchStart = Date()
    @ObservationIgnored private var lastHeard = Date()
    @ObservationIgnored private var pingToken: UInt32 = 0
    @ObservationIgnored private var pingSent = Date()
    @ObservationIgnored private var timer: Timer?

    init() {
        #if DEBUG
        let test = ProcessInfo.processInfo.environment["IPHONEMOUSE_PAIRING"].flatMap(Pairing.init(code:))
        #else
        let test: Pairing? = nil
        #endif
        let saved = test ?? PairingStore.load()
        pairing = saved
        macName = saved?.name ?? "Mac"
    }

    func pair(_ new: Pairing) {
        PairingStore.save(new)
        pairing = new
        macName = new.name
        if isActive { connect() }
    }

    func forget() {
        disconnect()
        PairingStore.delete()
        pairing = nil
    }

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        timer?.invalidate()
        guard active else { return disconnect() }
        searchStart = .now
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
        isWelcomed = false
        latency = nil
        if status != .searching { searchStart = .now }
        status = .searching
        isSlowToConnect = false
    }

    private func connect() {
        disconnect()
        guard let pairing else { return }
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
            isWelcomed = true
            macName = name
            status = version != Message.protocolVersion ? .needsUpdate : canControl ? .connected : .needsPermission
        case let .pong(token) where token == pingToken:
            latency = Int(Date.now.timeIntervalSince(pingSent) * 1000)
        default: break
        }
    }

    private func tick() {
        guard pairing != nil else { return }
        if isWelcomed {
            if Date.now.timeIntervalSince(lastHeard) > 4 { return connect() }
            pingToken &+= 1
            pingSent = .now
            channel?.send(.ping(pingToken))
        } else {
            isSlowToConnect = Date.now.timeIntervalSince(searchStart) > 6
            if channel == nil || Date.now.timeIntervalSince(attemptStart) > 8 {
                let slow = isSlowToConnect
                connect()
                isSlowToConnect = slow
            }
        }
    }
}
