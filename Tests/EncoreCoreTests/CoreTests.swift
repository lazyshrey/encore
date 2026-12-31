import Testing
@testable import EncoreCore

@Suite struct WireTests {
    @Test func encodesCapturedFrames() {
        #expect(Message(0x0100).encoded == [0xAA, 0x07, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00])
        #expect(Message(0x0404, sequence: 0x06, [0x01, 0x01, 0x01]).encoded
            == [0xAA, 0x0A, 0x00, 0x00, 0x04, 0x04, 0x06, 0x03, 0x00, 0x01, 0x01, 0x01])
    }

    @Test func lengthIsLEB128() {
        let encoded = Message(0x0418, [UInt8](repeating: 1, count: 124)).encoded
        #expect(Array(encoded.prefix(3)) == [0xAA, 0x83, 0x01])
        var decoder = FrameDecoder()
        #expect(decoder.push(encoded).first?.payload.count == 124)
    }

    @Test func decodesByteByByteAndSkipsJunk() {
        var decoder = FrameDecoder()
        let bytes: [UInt8] = [0x13, 0x37] + Message(0x8106, sequence: 9, [0, 1, 1, 90]).encoded + Message(0x0204, [2]).encoded
        let messages = bytes.flatMap { decoder.push([$0]) }
        #expect(messages == [Message(0x8106, sequence: 9, [0, 1, 1, 90]), Message(0x0204, [2])])
    }

    @Test func joinsSlices() {
        let whole = Array(Message(0x8122, sequence: 5, [1, 2, 3, 4, 5, 6]).encoded.dropFirst(4))
        func slice(_ kind: UInt8, _ counter: UInt8, _ data: ArraySlice<UInt8>) -> [UInt8] {
            [0xAA, UInt8(3 + data.count), kind, 0, counter] + data
        }
        var decoder = FrameDecoder()
        let bytes = slice(1, 0, whole[..<4]) + slice(2, 1, whole[4..<7]) + slice(3, 2, whole[7...])
        #expect(decoder.push(bytes) == [Message(0x8122, sequence: 5, [1, 2, 3, 4, 5, 6])])
    }

    @Test func unpromptedMarkerAndBadLength() {
        var decoder = FrameDecoder()
        #expect(decoder.push([0xAA, 0x0A, 0x08, 0x00, 0x04, 0x02, 0x00, 0x03, 0x00, 0x01, 0x01, 0x01]).first?.payload == [1, 1, 1])
        // An impossible length is skipped, and what follows still decodes
        #expect(decoder.push([0xAA, 0xFF, 0xFF, 0x7F] + Message(0x0204, [7]).encoded) == [Message(0x0204, [7])])
    }

    @Test func survivesRandomBytes() {
        var generator = SystemRandomNumberGenerator()
        var decoder = FrameDecoder()
        for _ in 0..<2000 {
            let noise = (0..<Int.random(in: 0...60)).map { _ in Bool.random() ? 0xAA : UInt8.random(in: 0...255, using: &generator) }
            for message in decoder.push(noise) {
                _ = Decode.presets(message.payload[...])
                _ = Decode.devices(message.payload[...])
                _ = Decode.gestures(message.payload[...])
                _ = Decode.firmware(message.payload[...])
            }
        }
    }
}

@Suite struct DecodingTests {
    @Test func battery() {
        #expect(Decode.battery([0x03, 0x01, 0x64, 0x02, 0xD0, 0x03, 0x00]) == [.left: Battery(level: 100, isCharging: false), .right: Battery(level: 80, isCharging: true)])
        #expect(Decode.battery([0x03, 0x01, 0x64]) == nil)
        #expect(Decode.battery([0x01, 0x03, 0xFF]) == [:])
    }

    @Test func wear() {
        #expect(Decode.wear([0x03, 0x01, 0x0F, 0x02, 0x05, 0x03, 0x04]) == [.left: .inEar, .right: .out])
        #expect(Decode.wear([0x01, 0x01, 0x04]) == [.left: .inCase])
    }

    @Test func firmware() { #expect(Decode.firmware([0x04] + Array("1,2,138,2,2,138,3,1,01,3,2,105".utf8)) == "138.138.105") }

    @Test func presetRoundTrip() {
        let preset = EQPreset(id: 5, name: "Zoë", bands: [EQBand(frequency: 31, gain: -6), EQBand(frequency: 16000, gain: 6)])
        #expect(Decode.presets([1, 1] + BudsClient.encode(preset, action: 0).dropFirst()) == [preset])
    }

    @Test func longNamesAreCutBetweenCharacters() {
        let bytes = BudsClient.encode(EQPreset(id: 0, name: String(repeating: "é", count: 15), bands: []), action: 1)
        #expect(bytes[4] == 20)
    }
}

@MainActor @Suite struct ClientTests {
    private func connected(_ configure: (BudsSimulator) -> Void = { _ in }) async throws -> (BudsClient, BudsSimulator) {
        let client = BudsClient(replyTimeout: .milliseconds(60), readBackDelay: .milliseconds(5))
        let buds = BudsSimulator()
        configure(buds)
        client.send = { bytes in buds.receive(bytes); return true }
        buds.reply = { [weak client] in client?.receive($0) }
        client.linkOpened()
        return (client, buds)
    }

    private func eventually(_ condition: () -> Bool) async throws -> Bool {
        for _ in 0..<200 {
            if condition() { return true }
            try await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    @Test func readsEverythingOnConnect() async throws {
        let (client, buds) = try await connected()
        #expect(try await eventually { client.isReady })
        let state = client.state
        #expect(state.productID == EncoAir5Pro.productID)
        #expect(state.firmware == "158.158.105")
        #expect(state.battery[.chargingCase] == Battery(level: 62, isCharging: true))
        #expect(state.noise == .smart)
        #expect(state.smartLevel == .medium)
        #expect(state.customPresets?.first?.bands.count == 10)
        #expect(state.action(.double, on: .right) == .next)
        #expect(state.devices.map(\.name) == ["MacBook Air", "iPhone", "iPad"])
        #expect(state.codec == .lhdcV5)
        // Subscribes with the count first
        #expect(buds.received.contains { $0.command == 0x0205 && $0.payload == [3, 1, 2, 3] })
    }

    @Test(arguments: NoiseMode.allCases) func noiseModes(mode: NoiseMode) async throws {
        let (client, buds) = try await connected()
        #expect(try await eventually { client.isReady })
        client.setNoise(mode)
        #expect(buds.received.last { $0.command == 0x0404 }?.payload == [1, 1, UInt8(1 << mode.writeBit)])
        try await Task.sleep(for: .milliseconds(40))
        #expect(client.state.noise == mode)
    }

    @Test func refusedWriteShowsTheTruth() async throws {
        let (client, _) = try await connected { $0.refuseNoise = true }
        #expect(try await eventually { client.isReady })
        client.setNoise(.off)
        #expect(client.problem == .needsBudInEar)
        #expect(try await eventually { client.state.noise == .smart })
    }

    @Test func spatialAndHiResExcludeEachOther() async throws {
        let (client, buds) = try await connected()
        #expect(try await eventually { client.isReady })
        client.set(.hiRes, true)
        client.set(.spatial, true)
        try await Task.sleep(for: .milliseconds(60))
        #expect(client.state.features[.hiRes] == false)
        #expect(client.state.features[.spatial] == true)
        #expect(buds.received.filter { $0.command == 0x0403 }.map(\.payload) == [[0x18, 1], [0x18, 0], [0x1B, 1]])
    }

    @Test func presetLifecycle() async throws {
        let (client, _) = try await connected()
        #expect(try await eventually { client.isReady })
        client.createPreset(name: "Gym", bands: EncoAir5Pro.customBands.map { EQBand(frequency: $0, gain: 1) })
        #expect(try await eventually { client.state.customPresets?.count == 2 && client.state.preset == 5 })
        var gym = try #require(client.state.customPresets?.last)
        gym.bands[0].gain = 6
        client.save(gym)
        #expect(try await eventually { client.state.customPresets?.last?.bands[0].gain == 6 })
        client.delete(gym)
        #expect(try await eventually { client.state.customPresets?.count == 1 && client.state.preset == 0 })
    }

    @Test func gesturesHoldCycleAndDevices() async throws {
        let (client, buds) = try await connected()
        #expect(try await eventually { client.isReady })
        client.setGesture(.triple, on: .left, to: .lowLatency)
        client.setHoldCycle([.off, .cancelling], on: .left)
        client.setHoldCycle([.off], on: .right)
        client.perform(.disconnect, on: client.state.devices[1])
        #expect(try await eventually { client.state.devices[1].isConnected == false })
        #expect(client.state.action(.triple, on: .left) == .lowLatency)
        #expect(client.state.holdCycle == [.left: [.off, .cancelling], .right: .all])
        #expect(buds.received.last { $0.command == 0x0429 }?.payload == [2, 0x11, 0x21, 0x31, 0x41, 0x51, 0x61])
    }

    @Test func answersTimeRequestAndFollowsPushes() async throws {
        let (client, buds) = try await connected()
        #expect(try await eventually { client.isReady })
        buds.push(0x0500, [0, 0, 0, 0])
        #expect(buds.received.last?.command == 0x8500)
        #expect(buds.received.last?.payload.count == 5)
        buds.push(0x0204, [0x03, 0x02, 0x03, 0x03])
        #expect(client.state.noise == .smart, "a hold-cycle push is not a mode")
        buds.push(0x0204, [0x02, 0x02, 0x01, 0x05, 0x02, 0x04])
        #expect(client.state.wear == [.left: .out, .right: .inCase])
    }

    @Test func silentLinkIsReported() async throws {
        var reopened = false
        let (client, _) = try await connected { $0.isSilent = true }
        client.linkLooksDead = { reopened = true }
        #expect(try await eventually { reopened })
        #expect(client.problem == .noAnswer)
    }
}
