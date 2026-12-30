import Foundation

public enum MouseButton: UInt8, CaseIterable, Sendable { case left, right, middle }

public enum ScrollPhase: UInt8, Sendable {
    case began, changed
    /// The deltas of an `ended` event carry the release velocity in points per second.
    case ended
}

/// Everything the phone can ask the Mac to do besides moving, clicking, scrolling and typing.
/// Raw values are part of the wire format: append, never renumber.
public enum Command: UInt8, CaseIterable, Sendable {
    case missionControl = 0, showDesktop, previousSpace, nextSpace, spotlight, screenshot, lockScreen
    case copy = 10, paste, cut, undo, redo, selectAll
    case closeWindow = 20, newTab, switchApp, back, forward
    case returnKey = 30, delete, escape, tab, space, arrowLeft, arrowRight, arrowUp, arrowDown
    case playPause = 50, nextTrack, previousTrack, volumeUp, volumeDown, mute
}

public enum Message: Equatable, Sendable {
    public static let protocolVersion: UInt8 = 1

    case hello(version: UInt8, name: String)
    case welcome(version: UInt8, name: String, canControl: Bool)
    case move(dx: Float, dy: Float)
    case scroll(dx: Float, dy: Float, phase: ScrollPhase)
    /// `startsNewClick` stops the Mac from merging this press into a double-click.
    case button(MouseButton, isDown: Bool, startsNewClick: Bool)
    case command(Command)
    case text(String)
    case ping(UInt32)
    case pong(UInt32)
    /// The Mac is asking its user whether to let the phone in.
    case awaitingApproval
    /// This side ended the connection on purpose. The phone then stays off, and the Mac asks again next time.
    case goodbye
    /// Whether the Mac's screen is locked. Sent after `welcome` and on every change.
    case screenLocked(Bool)
}

public enum WireError: Error, Equatable { case malformed, tooLarge }

// Frame: UInt16 body length (big endian), then a type byte and its payload.
extension Message {
    static let maxBodyLength = 4096
    /// Longest UTF-8 chunk of text sent in one message.
    static let maxTextLength = 2048

    /// Splits long text on character boundaries so each piece fits in one frame.
    public static func textMessages(for string: String) -> [Message] {
        var result: [Message] = [], chunk = "", size = 0
        for character in string {
            let length = character.utf8.count
            guard length <= maxTextLength else { continue }
            if size + length > maxTextLength {
                result.append(.text(chunk)); chunk = ""; size = 0
            }
            chunk.append(character); size += length
        }
        if !chunk.isEmpty { result.append(.text(chunk)) }
        return result
    }

    public func encoded() -> Data {
        var body = Data()
        func put(_ value: UInt32) { withUnsafeBytes(of: value.bigEndian) { body.append(contentsOf: $0) } }
        func put(_ value: Float) { put(value.bitPattern) }
        switch self {
        case let .hello(version, name):
            body.append(contentsOf: [1, version]); body.append(contentsOf: name.utf8.prefix(200))
        case let .welcome(version, name, canControl):
            body.append(contentsOf: [2, version, canControl ? 1 : 0]); body.append(contentsOf: name.utf8.prefix(200))
        case let .move(dx, dy):
            body.append(3); put(dx); put(dy)
        case let .scroll(dx, dy, phase):
            body.append(contentsOf: [4, phase.rawValue]); put(dx); put(dy)
        case let .button(button, isDown, startsNewClick):
            body.append(contentsOf: [5, button.rawValue, isDown ? 1 : 0, startsNewClick ? 1 : 0])
        case let .command(command):
            body.append(contentsOf: [6, command.rawValue])
        case let .text(string):
            body.append(7); body.append(contentsOf: string.utf8)
        case let .ping(token): body.append(8); put(token)
        case let .pong(token): body.append(9); put(token)
        case .awaitingApproval: body.append(10)
        case .goodbye: body.append(11)
        case let .screenLocked(isLocked): body.append(contentsOf: [12, isLocked ? 1 : 0])
        }
        precondition(body.count <= Self.maxBodyLength, "Use textMessages(for:) for long text")
        return Data([UInt8(body.count >> 8), UInt8(body.count & 0xFF)]) + body
    }

    /// Returns nil for message types this version doesn't know, so newer peers can add some.
    static func decode(_ body: [UInt8]) throws -> Message? {
        guard let type = body.first else { throw WireError.malformed }
        func byte(_ index: Int) throws -> UInt8 {
            guard index < body.count else { throw WireError.malformed }
            return body[index]
        }
        func word(_ index: Int) throws -> UInt32 {
            guard index + 4 <= body.count else { throw WireError.malformed }
            return body[index..<index + 4].reduce(0) { $0 << 8 | UInt32($1) }
        }
        func float(_ index: Int) throws -> Float {
            let value = Float(bitPattern: try word(index))
            guard value.isFinite, abs(value) < 1_000_000 else { throw WireError.malformed }
            return value
        }
        func string(from index: Int) throws -> String {
            guard index <= body.count else { throw WireError.malformed }
            return String(decoding: body[index...], as: UTF8.self)
        }
        switch type {
        case 1: return .hello(version: try byte(1), name: try string(from: 2))
        case 2: return .welcome(version: try byte(1), name: try string(from: 3), canControl: try byte(2) == 1)
        case 3: return .move(dx: try float(1), dy: try float(5))
        case 4:
            guard let phase = ScrollPhase(rawValue: try byte(1)) else { throw WireError.malformed }
            return .scroll(dx: try float(2), dy: try float(6), phase: phase)
        case 5:
            guard let button = MouseButton(rawValue: try byte(1)) else { throw WireError.malformed }
            return .button(button, isDown: try byte(2) == 1, startsNewClick: try byte(3) == 1)
        case 6: return Command(rawValue: try byte(1)).map(Message.command)
        case 7: return .text(try string(from: 1))
        case 8: return .ping(try word(1))
        case 9: return .pong(try word(1))
        case 10: return .awaitingApproval
        case 11: return .goodbye
        case 12: return .screenLocked(try byte(1) == 1)
        default: return nil
        }
    }
}

/// Turns a TCP byte stream back into messages.
public struct MessageDecoder {
    private var buffer: [UInt8] = []
    public init() {}

    public mutating func append(_ data: Data) throws -> [Message] {
        buffer.append(contentsOf: data)
        var messages: [Message] = [], offset = 0
        while buffer.count - offset >= 2 {
            let length = Int(buffer[offset]) << 8 | Int(buffer[offset + 1])
            guard length <= Message.maxBodyLength else { throw WireError.tooLarge }
            guard buffer.count - offset >= 2 + length else { break }
            if let message = try Message.decode(Array(buffer[offset + 2..<offset + 2 + length])) {
                messages.append(message)
            }
            offset += 2 + length
        }
        buffer.removeFirst(offset)
        return messages
    }
}
