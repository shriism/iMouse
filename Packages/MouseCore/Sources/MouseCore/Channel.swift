import Foundation
import Network

/// A message stream over one connection. Use from the main queue only.
public final class Channel {
    public var onReady: (() -> Void)?
    public var onMessage: ((Message) -> Void)?
    /// Called while the connection can't get through yet, such as when the Mac isn't found.
    public var onWaiting: ((NWError) -> Void)?
    /// Called once, when the connection ends for any reason other than `cancel()`.
    public var onClose: ((NWError?) -> Void)?

    private let connection: NWConnection
    private var decoder = MessageDecoder()
    private var isClosed = false
    private var sendsInFlight = 0
    private var pendingMove = SIMD2<Float>.zero

    public init(_ connection: NWConnection) { self.connection = connection }

    public func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self, !self.isClosed else { return }
            switch state {
            case .ready: self.onReady?(); self.receive()
            case let .waiting(error): self.onWaiting?(error)
            case let .failed(error): self.close(error)
            case .cancelled: self.close(nil)
            default: break
            }
        }
        connection.start(queue: .main)
    }

    public func cancel() {
        guard !isClosed else { return }
        isClosed = true
        connection.cancel()
    }

    /// Says goodbye, then closes once that has been sent. Closing at once could lose it.
    public func dismiss() {
        guard !isClosed else { return }
        isClosed = true
        let connection = connection
        connection.send(content: Message.goodbye.encoded(), contentContext: .finalMessage, completion: .contentProcessed { _ in
            // Leave a moment for delivery; the other side normally closes first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { connection.cancel() }
        })
    }

    public func send(_ message: Message) {
        guard !isClosed else { return }
        if case let .move(dx, dy) = message {
            // On a slow link, merge movement instead of queueing it, so the cursor never lags behind.
            pendingMove += SIMD2(dx, dy)
            if sendsInFlight < 3 { flushMove() }
        } else {
            flushMove() // A click must land where the cursor was when it was made.
            write(message)
        }
    }

    private func flushMove() {
        guard pendingMove != .zero else { return }
        let move = pendingMove
        pendingMove = .zero
        write(.move(dx: move.x, dy: move.y))
    }

    private func write(_ message: Message) {
        sendsInFlight += 1
        connection.send(content: message.encoded(), completion: .contentProcessed { [weak self] error in
            guard let self, !self.isClosed else { return }
            self.sendsInFlight -= 1
            if let error { self.close(error) } else { self.flushMove() }
        })
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, isComplete, error in
            guard let self, !self.isClosed else { return }
            if let data {
                do {
                    for message in try self.decoder.append(data) where !self.isClosed { self.onMessage?(message) }
                } catch { return self.close(nil) }
            }
            guard !self.isClosed else { return }
            if isComplete || error != nil { self.close(error) } else { self.receive() }
        }
    }

    private func close(_ error: NWError?) {
        guard !isClosed else { return }
        cancel()
        onClose?(error)
    }
}
