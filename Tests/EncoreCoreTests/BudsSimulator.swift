import Foundation
@testable import EncoreCore

/// A stand-in for the earbuds that speaks the same bytes: for the tests
@MainActor
final class BudsSimulator {
    var reply: ([UInt8]) -> Void = { _ in }
    /// Every request that came in
    private(set) var received: [Message] = []
    var refuseNoise = false
    var isSilent = false

    private var decoder = FrameDecoder()
    private var noise = NoiseMode.smart
    private var features: [UInt8: UInt8] = [0x05: 0, 0x04: 1, 0x0B: 0, 0x11: 1, 0x18: 0, 0x06: 0, 0x1B: 0, 0x1D: 1, 0x27: 0, 0x28: 0, 0x37: 1]
    private var preset: UInt8 = 4
    private var custom = [EQPreset(id: 4, name: "Late night", bands: zip(EncoAir5Pro.customBands, [4, 5, 3, 1, -1, -2, 0, 2, 3, 2]).map { EQBand(frequency: $0, gain: $1) })]
    private var bass: Int8 = 2
    private var alertVolume: UInt8 = 6
    private var gestures: [GestureSlot] = [1, 2].flatMap { side in
        [(1, 0x01), (2, side == 1 ? 0x05 : 0x06), (3, 0x03), (4, 0x08), (5, 0x07)].map {
            GestureSlot(device: side, button: 1, act: $0.0, function: $0.1)
        }
    }
    private var hold: [UInt8: UInt8] = [3: 0x06, 4: 0x07]
    private var devices: [(address: [UInt8], name: String, state: UInt8, flags: UInt8)] = [
        ([0x10, 0x20, 0x30, 0x40, 0x50, 0x60], "MacBook Air", 2, 0b0111),
        ([0x11, 0x21, 0x31, 0x41, 0x51, 0x61], "iPhone", 2, 0),
        ([0x12, 0x22, 0x32, 0x42, 0x52, 0x62], "iPad", 0, 0),
    ]

    init() {}

    func receive(_ bytes: [UInt8]) {
        for message in decoder.push(bytes) {
            received.append(message)
            if !isSilent, !message.isReply { handle(message) }
        }
    }

    func push(_ command: UInt16, _ payload: [UInt8]) { reply(Message(command, sequence: 0xFF, payload).encoded) }

    private func handle(_ message: Message) {
        let p = message.payload
        func answer(_ payload: [UInt8]) { reply(Message(message.command | 0x8000, sequence: message.sequence, payload).encoded) }
        switch message.command {
        case 0x0100: answer([0x00] + [UInt8](repeating: 0xFF, count: 5) + [0x7F, 0x7F, 0xFF])
        case 0x0103: answer([0x00, 0x10, 0xC4, 0x06])
        case 0x0105: answer([0x00, 0x04] + Array("1,1,01,1,2,158,2,2,158,3,2,105".utf8))
        case 0x0106: answer([0x00, 0x03, 0x01, 78, 0x02, 84, 0x03, 62 | 0x80])
        case 0x0108: answer([0x00, UInt8(gestures.count)] + gestures.flatMap { [$0.device, $0.button, $0.act, $0.function] })
        case 0x0109: answer([0x00, 0x03, 0x01, 0x07, 0x02, 0x07, 0x03, 0x04])
        case 0x010C:
            switch p.first {
            case 0x02: answer([0x00, 0x02, p[1], hold[p[1]] ?? 7])
            case 0x04: answer([0x00, 0x04, 0x01, 0x20, 0x00])
            default: answer([0x00] + noiseReport)
            }
        case 0x010D:
            let pairs = p.dropFirst().compactMap { id in features[id].map { [id, $0] } }
            answer([0x00, UInt8(pairs.count)] + pairs.flatMap { $0 })
        case 0x010F: answer([0x00, preset])
        case 0x0112:
            answer([0x00, UInt8(devices.count)] + devices.flatMap { device in
                let name = Array(device.name.utf8)
                return device.address.reversed() + [UInt8(3 + name.count), device.state, device.flags, UInt8(name.count)] + name
            })
        case 0x0114: answer([0x00, 0x08])
        case 0x0122:
            answer([0x00, UInt8(custom.count)] + custom.flatMap { item in
                [item.id == preset ? 1 : 0] + BudsClient.encode(item, action: 0).dropFirst()
            })
        case 0x0124: answer([0x00, 0xFB, 0x05, UInt8(bitPattern: bass)])
        case 0x0130: answer([0x00, alertVolume])
        case 0x0200: answer([0x00, 0x04, 0x01, 0x02, 0x03, 0x08])
        case 0x0400: answer([0x00])
        case 0x0401:
            let slot = GestureSlot(device: p[1], button: p[2], act: p[3], function: p[4])
            gestures.removeAll { $0.device == slot.device && $0.button == slot.button && $0.act == slot.act }
            gestures.append(slot)
            answer([0x00])
        case 0x0403:
            guard features[p[0]] != nil else { return answer([0x01]) }
            features[p[0]] = p[1]
            answer([0x00])
        case 0x0404:
            if p[0] == 0x02 {
                hold[p[1]] = p[2]
                return answer([0x00])
            }
            guard !refuseNoise else { return answer([0x0E]) }
            if let mode = NoiseMode.allCases.first(where: { 1 << $0.writeBit == Int(p[2]) }) { noise = mode }
            answer([0x00])
            push(0x0204, [0x03] + noiseReport)
        case 0x0406:
            preset = p[0]
            answer([0x00])
            push(0x0504, [preset])
        case 0x0418:
            guard var item = Decode.presets([0x01, 0x00] + p.dropFirst())?.first else { return answer([0x01]) }
            switch p[0] {
            case 0x01:
                item.id = (4...6).first { id in !custom.contains { $0.id == id } } ?? 6
                custom.append(item)
                preset = item.id
            case 0x02:
                custom = custom.map { $0.id == item.id ? item : $0 }
                preset = item.id
            default:
                custom.removeAll { $0.id == item.id }
                if preset == item.id { preset = 0 }
            }
            answer([0x00, item.id])
        case 0x041B:
            bass = Int8(bitPattern: p[2])
            answer([0x00])
        case 0x0427:
            alertVolume = p[0]
            answer([0x00, alertVolume])
        case 0x0429:
            if let index = devices.firstIndex(where: { $0.address == Array(p.dropFirst()) }) {
                switch p[0] {
                case 0x01: devices[index].state = 2
                case 0x02: devices[index].state = 0
                default: devices.remove(at: index)
                }
            }
            answer([0x00])
        default: answer([0x00])
        }
    }

    private var noiseReport: [UInt8] {
        let mask = UInt16(1) << noise.reportBit
        return [0x01, 0x01, UInt8(mask & 0xFF), UInt8(mask >> 8)]
    }
}
