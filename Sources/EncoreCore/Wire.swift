import Foundation

/// One message of the earbuds' settings protocol.
///
///     AA <length, LEB128> <slice> 00 [<slice counter>] <command LE> <seq> <payload length LE> <payload>
public struct Message: Equatable, Sendable {
    public var command: UInt16
    public var sequence: UInt8
    public var payload: [UInt8]

    public init(_ command: UInt16, sequence: UInt8 = 0, _ payload: [UInt8] = []) {
        self.command = command
        self.sequence = sequence
        self.payload = payload
    }

    public var isReply: Bool { command & 0x8000 != 0 }

    public var encoded: [UInt8] {
        let count = UInt16(payload.count)
        let body: [UInt8] = [0x00, 0x00, UInt8(command & 0xFF), UInt8(command >> 8), sequence,
                             UInt8(count & 0xFF), UInt8(count >> 8)] + payload
        return [0xAA] + LEB128.encode(body.count) + body
    }
}

enum LEB128 {
    static func encode(_ value: Int) -> [UInt8] {
        var rest = value
        var bytes: [UInt8] = []
        repeat {
            let low = UInt8(rest & 0x7F)
            rest >>= 7
            bytes.append(rest == 0 ? low : low | 0x80)
        } while rest != 0
        return bytes
    }
}

/// Turns the byte stream back into messages: finds frame starts, waits for whole frames and joins slices.
public struct FrameDecoder: Sendable {
    private var buffer: [UInt8] = []
    private var slices: [UInt8]?
    private static let maximumLength = 4096

    public init() {}

    public mutating func push(_ bytes: some Sequence<UInt8>) -> [Message] {
        buffer.append(contentsOf: bytes)
        var messages: [Message] = []
        while let body = nextBody() {
            if let message = message(from: body) { messages.append(message) }
        }
        return messages
    }

    /// The bytes after the length field of the next whole frame
    private mutating func nextBody() -> [UInt8]? {
        while true {
            guard let start = buffer.firstIndex(of: 0xAA) else {
                buffer.removeAll()
                return nil
            }
            if start > 0 { buffer.removeFirst(start) }
            var length = 0
            var index = 1
            var complete = false
            while index < buffer.count, index <= 3 {
                length |= Int(buffer[index] & 0x7F) << (7 * (index - 1))
                index += 1
                if buffer[index - 1] & 0x80 == 0 { complete = true; break }
            }
            if !complete, index <= 3 { return nil }
            guard complete, (2...Self.maximumLength).contains(length) else {
                buffer.removeFirst()
                continue
            }
            guard buffer.count >= index + length else { return nil }
            let body = Array(buffer[index..<index + length])
            buffer.removeFirst(index + length)
            return body
        }
    }

    private mutating func message(from body: [UInt8]) -> Message? {
        // Bit 3 marks messages the earbuds send unprompted
        switch body[0] & 0x07 {
        case 0:
            return Self.parse(body.dropFirst(2))
        case 1:
            slices = Array(body.dropFirst(3))
        case 2:
            slices?.append(contentsOf: body.dropFirst(3))
        case 3:
            guard let start = slices else { return nil }
            slices = nil
            return Self.parse((start + body.dropFirst(3))[...])
        default:
            break
        }
        return nil
    }

    private static func parse(_ body: ArraySlice<UInt8>) -> Message? {
        let bytes = Array(body)
        guard bytes.count >= 5 else { return nil }
        let command = UInt16(bytes[0]) | UInt16(bytes[1]) << 8
        let declared = Int(bytes[3]) | Int(bytes[4]) << 8
        // Some firmware declares the feature bitmap shorter than it is
        let payload = command == 0x8100 ? Array(bytes[5...]) : Array(bytes[5...].prefix(declared))
        return Message(command, sequence: bytes[2], payload)
    }
}
