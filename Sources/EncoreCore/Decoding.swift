import Foundation

/// Decoders for reply and push payloads. Every one of them returns nil for anything short or malformed
enum Decode {
    /// `<count> <part> <level | charging bit>...`; a level of 0 or above 100 means "not known"
    static func battery(_ bytes: ArraySlice<UInt8>) -> [BudPart: Battery]? {
        guard let pairs = pairs(bytes) else { return nil }
        var result: [BudPart: Battery] = [:]
        for (id, raw) in pairs {
            let level = Int(raw & 0x7F)
            guard let part = BudPart(rawValue: id), (1...100).contains(level) else { continue }
            result[part] = Battery(level: level, isCharging: raw & 0x80 != 0)
        }
        return result
    }

    static func wear(_ bytes: ArraySlice<UInt8>) -> [BudPart: Wear]? {
        guard let pairs = pairs(bytes), !pairs.isEmpty else { return nil }
        var result: [BudPart: Wear] = [:]
        for (id, raw) in pairs {
            guard let part = BudPart(rawValue: id) else { return nil }
            if part != .chargingCase { result[part] = Wear(bits: raw) }
        }
        return result
    }

    static func pairs(_ bytes: ArraySlice<UInt8>) -> [(UInt8, UInt8)]? {
        let bytes = Array(bytes)
        guard let count = bytes.first.map(Int.init), bytes.count >= 1 + count * 2 else { return nil }
        return (0..<count).map { (bytes[1 + $0 * 2], bytes[2 + $0 * 2]) }
    }

    static func mask(_ bytes: ArraySlice<UInt8>) -> UInt32? {
        guard !bytes.isEmpty else { return nil }
        return bytes.prefix(4).enumerated().reduce(0) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) }
    }

    static func gestures(_ bytes: ArraySlice<UInt8>) -> [GestureSlot]? {
        let bytes = Array(bytes)
        guard let count = bytes.first.map(Int.init), count > 0, bytes.count >= 1 + count * 4 else { return nil }
        return (0..<count).map {
            let at = 1 + $0 * 4
            return GestureSlot(device: bytes[at], button: bytes[at + 1], act: bytes[at + 2], function: bytes[at + 3])
        }
    }

    /// `<count>` then `<selected> <min> <max> <id> <name length> <name> <bands> [<frequency LE> <gain>]...`
    static func presets(_ bytes: ArraySlice<UInt8>) -> [EQPreset]? {
        var reader = Reader(bytes)
        guard let count = reader.byte() else { return nil }
        var result: [EQPreset] = []
        for _ in 0..<count {
            guard reader.byte() != nil, let low = reader.byte(), let high = reader.byte(), let id = reader.byte(),
                  let nameLength = reader.byte(), let name = reader.bytes(Int(nameLength)), let bandCount = reader.byte() else { return nil }
            var bands: [EQBand] = []
            for _ in 0..<bandCount {
                guard let raw = reader.bytes(3) else { return nil }
                bands.append(EQBand(frequency: Int(raw[0]) | Int(raw[1]) << 8, gain: Int(Int8(bitPattern: raw[2]))))
            }
            // Presets made by some apps carry 00 00 instead of a range
            let range = (Int(Int8(bitPattern: low)), Int(Int8(bitPattern: high)))
            let valid = range.0 < range.1
            result.append(EQPreset(id: id, name: String(decoding: name, as: UTF8.self), bands: bands,
                                   minimum: valid ? range.0 : -6, maximum: valid ? range.1 : 6))
        }
        return result
    }

    /// `<count>` then `<address, reversed> <length> <state> <flags> <name length> <name>`
    static func devices(_ bytes: ArraySlice<UInt8>) -> [ConnectedDevice]? {
        var reader = Reader(bytes)
        guard let count = reader.byte() else { return nil }
        var result: [ConnectedDevice] = []
        for _ in 0..<count {
            guard let address = reader.bytes(6), let length = reader.byte(), let body = reader.bytes(Int(length)), body.count >= 3 else { return nil }
            result.append(ConnectedDevice(address: address.reversed(), name: String(decoding: body[3...].prefix(Int(body[2])), as: UTF8.self),
                                          isConnected: body[0] == 2, isThisDevice: body[1] & 1 != 0, isPlaying: body[1] & 4 != 0))
        }
        return result
    }

    /// `<count>` then comma-joined `device,kind,version` triples; kind 2 is the firmware people see
    static func firmware(_ bytes: ArraySlice<UInt8>) -> String? {
        let fields = String(decoding: bytes.dropFirst(), as: UTF8.self).split(separator: ",").map(String.init)
        let versions = stride(from: 0, to: fields.count - 2, by: 3).filter { fields[$0 + 1] == "2" }.map { fields[$0 + 2] }
        return versions.isEmpty ? nil : versions.joined(separator: ".")
    }
}

struct Reader {
    private var rest: ArraySlice<UInt8>
    init(_ bytes: ArraySlice<UInt8>) { rest = bytes }
    mutating func byte() -> UInt8? { rest.popFirst() }
    mutating func bytes(_ count: Int) -> [UInt8]? {
        guard rest.count >= count else { return nil }
        defer { rest = rest.dropFirst(count) }
        return Array(rest.prefix(count))
    }
}
