import Foundation
import Observation

/// Speaks the settings protocol with one pair of earbuds and keeps `state` equal to what they report.
/// A write shows at once, then is read back: the earbuds have the last word.
@MainActor @Observable
public final class BudsClient {
    public enum Problem: Equatable, Sendable {
        case needsBudInEar
        case refused(UInt16, UInt8)
        case noAnswer
    }

    public private(set) var state = BudsState()
    /// The first round of reads is done
    public private(set) var isReady = false
    public private(set) var problem: Problem?
    public private(set) var isFinding = false

    /// Writes bytes to the link; false when it is not open
    @ObservationIgnored public var send: ([UInt8]) -> Bool = { _ in false }
    /// The earbuds stopped answering: the link has to be opened again
    @ObservationIgnored public var linkLooksDead: () -> Void = {}
    @ObservationIgnored public var log: (String) -> Void = { _ in }

    private struct Request {
        var message: Message
        var completion: ((UInt8?) -> Void)?
    }

    @ObservationIgnored private var decoder = FrameDecoder()
    @ObservationIgnored private var queue: [Request] = []
    @ObservationIgnored private var inFlight: Request?
    @ObservationIgnored private var timeout: Task<Void, Never>?
    @ObservationIgnored private var delayed: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var sequence: UInt8 = 0
    @ObservationIgnored private var silentRequests = 0
    @ObservationIgnored private var heardAnything = false
    private let replyTimeout: Duration
    private let readBackDelay: Duration

    public init(replyTimeout: Duration = .milliseconds(900), readBackDelay: Duration = .milliseconds(250)) {
        self.replyTimeout = replyTimeout
        self.readBackDelay = readBackDelay
    }

    // MARK: Link

    public func linkOpened() {
        reset()
        state = BudsState()
        isReady = false
        query(0x0100) { [weak self] _ in self?.introduce() }
    }

    public func linkClosed() {
        reset()
        isReady = false
        isFinding = false
        state.wear = [:]
        state.devices = []
    }

    private func reset() {
        decoder = FrameDecoder()
        queue = []
        inFlight = nil
        timeout?.cancel()
        delayed.values.forEach { $0.cancel() }
        delayed = [:]
        silentRequests = 0
        heardAnything = false
        problem = nil
    }

    private func introduce() {
        let can = state.capabilities
        query(0x0103)
        // Leaves the vendor mode an OPPO phone's system app may have set for this host, which redirects the game switch
        if can.gameSoundType { query(0x0102, [0xFF, 0xFF]) }
        query(0x0200)
        refresh { [weak self] in self?.isReady = true }
    }

    public func refresh(then done: (() -> Void)? = nil) {
        let can = state.capabilities
        query(0x0106)
        query(0x0109)
        if can.noiseControl {
            query(0x010C, [0x01, 0x01])
            query(0x010C, [0x04, 0x01])
        }
        readFeatures()
        if can.presets { query(0x010F) }
        if can.customPresets { query(0x0122) }
        if can.bassLevel { query(0x0124) }
        if can.gestures { readGestures() }
        if can.alertVolume { query(0x0130) }
        if can.codec { query(0x0114) }
        if can.deviceList { query(0x0112) }
        query(0x0105) { _ in done?() }
    }

    public func refreshCodec() { if isReady, state.capabilities.codec { query(0x0114) } }

    private func readFeatures() { query(0x010D, [UInt8(EncoAir5Pro.statusQuery.count)] + EncoAir5Pro.statusQuery) }

    private func readGestures() {
        query(0x0108)
        query(0x010C, [0x02, 0x03])
        query(0x010C, [0x02, 0x04])
    }

    // MARK: Requests

    private func query(_ command: UInt16, _ payload: [UInt8] = [], completion: ((UInt8?) -> Void)? = nil) {
        queue.append(Request(message: Message(command, payload), completion: completion))
        pump()
    }

    /// Sends one request at a time: the earbuds drop frames that arrive in a burst
    private func pump() {
        guard inFlight == nil, !queue.isEmpty else { return }
        var request = queue.removeFirst()
        sequence = sequence >= 0xBF ? 1 : sequence + 1
        request.message.sequence = sequence
        // Registered before sending: the reply may arrive while `send` is still running
        inFlight = request
        let expected = sequence
        timeout?.cancel()
        timeout = Task { [weak self, replyTimeout] in
            try? await Task.sleep(for: replyTimeout)
            guard !Task.isCancelled else { return }
            self?.requestTimedOut(expected)
        }
        if !send(request.message.encoded) {
            timeout?.cancel()
            inFlight = nil
            queue = []
        }
    }

    private func requestTimedOut(_ expected: UInt8) {
        guard let request = inFlight, request.message.sequence == expected else { return }
        inFlight = nil
        silentRequests += 1
        log(String(format: "No reply to %04X", request.message.command))
        if silentRequests >= 6, !heardAnything {
            problem = .noAnswer
            queue = []
            linkLooksDead()
            return
        }
        // Fresh links can swallow the first frames
        if request.message.command == 0x0100, silentRequests < 6 {
            queue.insert(request, at: 0)
        } else {
            request.completion?(nil)
        }
        pump()
    }

    public func receive(_ data: some Sequence<UInt8>) {
        for message in decoder.push(data) {
            heardAnything = true
            handle(message)
        }
    }

    private func handle(_ message: Message) {
        guard message.isReply else {
            handleUnprompted(message)
            return
        }
        apply(reply: message)
        guard let request = inFlight, request.message.command == message.command & 0x7FFF else { return }
        inFlight = nil
        silentRequests = 0
        timeout?.cancel()
        request.completion?(message.payload.first ?? 0)
        pump()
    }

    // MARK: What the earbuds say

    private func apply(reply: Message) {
        let payload = reply.payload
        guard payload.first == 0 else { return }
        let body = payload.dropFirst()
        switch reply.command {
        case 0x8100: state.capabilities = Capabilities(bitmap: Array(body))
        case 0x8103:
            guard body.count >= 3 else { return }
            state.productID = Decode.mask(body.prefix(3))
        case 0x8105: if let firmware = Decode.firmware(body) { state.firmware = firmware }
        case 0x8106: if let battery = Decode.battery(body) { merge(battery) }
        case 0x8109: if let wear = Decode.wear(body) { state.wear.merge(wear) { $1 } }
        case 0x8108: if let gestures = Decode.gestures(body) { state.gestures = gestures }
        case 0x810C: applyNoise(body)
        case 0x810D: applyFeatures(body)
        case 0x810F: state.preset = body.first
        case 0x8112: if let devices = Decode.devices(body) { state.devices = devices }
        case 0x8114: state.codec = body.first.flatMap(LinkCodec.init)
        case 0x8122: if let presets = Decode.presets(body) { state.customPresets = presets }
        case 0x8124: applyBass(body)
        case 0x8130: state.alertVolume = body.first.map(Int.init)
        case 0x8200: subscribe(to: Array(body))
        default: break
        }
    }

    private func subscribe(to offered: [UInt8]) {
        guard let count = offered.first else { return }
        let codes = offered.dropFirst().prefix(Int(count)).filter { [0x01, 0x02, 0x03].contains($0) }
        guard !codes.isEmpty else { return }
        if state.capabilities.bulkSubscribe {
            query(0x0205, [UInt8(codes.count)] + codes)
        } else {
            codes.forEach { query(0x0201, [$0]) }
        }
    }

    private func handleUnprompted(_ message: Message) {
        let payload = message.payload
        switch message.command {
        case 0x0204:
            guard let event = payload.first else { return }
            let body = payload.dropFirst()
            switch event {
            case 0x01: if let battery = Decode.battery(body) { merge(battery) }
            case 0x02: if let wear = Decode.wear(body) { state.wear.merge(wear) { $1 } }
            case 0x03: applyNoise(body)
            case 0x05: if let on = body.last { state.features[state.gameFeature] = on != 0 }
            case 0x06: if let devices = Decode.devices(body) { state.devices = devices }
            case 0xF2: answer(message, [0x00, 0xF2])
            default: break
            }
        case 0x0500:
            let now = UInt32(clamping: Int(Date().timeIntervalSince1970)).littleEndian
            answer(message, [0x00] + withUnsafeBytes(of: now, Array.init))
        case 0x0503: applyFeatures(payload[...])
        case 0x0504: state.preset = payload.first
        case 0x0506: if let presets = Decode.presets(payload[...]) { state.customPresets = presets }
        case 0x0508: applyBass(payload[...])
        case 0x050C: answer(message, [0x00, 0x01, 0x00])
        case 0x051C: answer(message, [0x00, 0x00, 0x00])
        case 0x051D: answer(message, [0x01])
        default: break
        }
    }

    private func answer(_ message: Message, _ payload: [UInt8]) {
        _ = send(Message(message.command | 0x8000, sequence: message.sequence, payload).encoded)
    }

    private func merge(_ battery: [BudPart: Battery]) { state.battery.merge(battery) { $1 } }

    private func applyBass(_ body: ArraySlice<UInt8>) {
        let bytes = Array(body)
        guard bytes.count >= 3 else { return }
        state.bassLevel = Int(Int8(bitPattern: bytes[2]))
    }

    private func applyFeatures(_ body: ArraySlice<UInt8>) {
        guard let pairs = Decode.pairs(body) else { return }
        for (id, value) in pairs { if let feature = Feature(rawValue: id) { state.features[feature] = value != 0 } }
    }

    private func applyNoise(_ body: ArraySlice<UInt8>) {
        let bytes = Array(body)
        guard bytes.count >= 3, let mask = Decode.mask(bytes[2...]) else { return }
        switch (bytes[0], bytes[1]) {
        case (0x01, 0x01):
            guard let mode = NoiseMode.reported(mask, level: state.cancellingLevel) else { return }
            state.noise = mode
            if mode.isCancelling { state.cancellingLevel = mode }
        case (0x02, 0x03): state.holdCycle[.left] = HoldCycle(rawValue: UInt8(mask & 7))
        case (0x02, 0x04): state.holdCycle[.right] = HoldCycle(rawValue: UInt8(mask & 7))
        case (0x04, 0x01):
            state.smartLevel = [NoiseMode.high, .medium, .low].first { mask & (1 << UInt32($0.writeBit)) != 0 }
        default: break
        }
    }

    // MARK: Changes

    /// Sends a write, then reads the setting back, also after a refusal so the display returns to the truth
    private func write(_ command: UInt16, _ payload: [UInt8], readBack: @escaping () -> Void) {
        problem = nil
        query(command, payload) { [weak self] status in
            guard let self else { return }
            if let status, status != 0 {
                problem = command == 0x0404 && status == 0x0E ? .needsBudInEar : .refused(command, status)
                log(String(format: "%04X refused with status %02X", command, status))
            }
            readBack()
        }
    }

    /// Runs `action` once things have been quiet under `key`: the earbuds answer a read with the old value for a moment
    private func after(_ delay: Duration, _ key: String, _ action: @escaping @MainActor () -> Void) {
        delayed[key]?.cancel()
        delayed[key] = Task {
            try? await Task.sleep(for: delay)
            if !Task.isCancelled { action() }
        }
    }

    public func clearProblem() { problem = nil }

    public func setNoise(_ mode: NoiseMode) {
        state.noise = mode
        if mode.isCancelling { state.cancellingLevel = mode }
        write(0x0404, [0x01, 0x01, 1 << UInt8(mode.writeBit)]) { [weak self] in
            guard let self else { return }
            after(readBackDelay, "noise") { self.query(0x010C, [0x01, 0x01]) }
        }
    }

    public func set(_ feature: Feature, _ on: Bool) {
        // The earbuds render spatial sound and hi-res exclusively
        if on, feature == .spatial, state.features[.hiRes] == true { writeFeature(.hiRes, false) }
        if on, feature == .hiRes, state.features[.spatial] == true { writeFeature(.spatial, false) }
        writeFeature(feature, on)
    }

    private func writeFeature(_ feature: Feature, _ on: Bool) {
        state.features[feature] = on
        let slow = feature == .gameMode || feature == .lowLatency
        write(0x0403, [feature.rawValue, on ? 1 : 0]) { [weak self] in
            guard let self else { return }
            // The game switch takes effect about a second after it is acknowledged
            after(slow ? .milliseconds(1300) : readBackDelay, "features") { self.readFeatures() }
        }
    }

    public func select(preset id: UInt8) {
        state.preset = id
        write(0x0406, [id]) { [weak self] in self?.readEQ() }
    }

    private func readEQ() {
        after(readBackDelay, "eq") { [self] in
            query(0x010F)
            if state.capabilities.customPresets { query(0x0122) }
        }
    }

    /// Saves a custom preset and selects it. The earbuds take the whole preset every time
    public func save(_ preset: EQPreset) {
        if let index = state.customPresets?.firstIndex(where: { $0.id == preset.id }) { state.customPresets?[index] = preset }
        state.preset = preset.id
        write(0x0418, Self.encode(preset, action: 0x02)) { [weak self] in self?.readEQ() }
    }

    public func createPreset(name: String, bands: [EQBand]) {
        let preset = EQPreset(id: 0, name: name, bands: bands)
        // The earbuds pick the id, so the new preset shows once it is read back
        write(0x0418, Self.encode(preset, action: 0x01)) { [weak self] in self?.readEQ() }
    }

    public func delete(_ preset: EQPreset) {
        state.customPresets?.removeAll { $0.id == preset.id }
        write(0x0418, Self.encode(preset, action: 0x03)) { [weak self] in self?.readEQ() }
    }

    nonisolated static func encode(_ preset: EQPreset, action: UInt8) -> [UInt8] {
        // Names come back cut at 20 bytes; cut here instead, between characters
        var name = preset.name
        while name.utf8.count > 20 { name.removeLast() }
        var bytes: [UInt8] = [action, UInt8(bitPattern: Int8(preset.minimum)), UInt8(bitPattern: Int8(preset.maximum)), preset.id,
                              UInt8(name.utf8.count)] + Array(name.utf8) + [UInt8(preset.bands.count)]
        for band in preset.bands {
            let gain = min(max(band.gain, preset.minimum), preset.maximum)
            bytes += [UInt8(band.frequency & 0xFF), UInt8(band.frequency >> 8), UInt8(bitPattern: Int8(gain))]
        }
        return bytes
    }

    public func setBass(level: Int) {
        let level = min(max(level, EncoAir5Pro.bassRange.lowerBound), EncoAir5Pro.bassRange.upperBound)
        state.bassLevel = level
        write(0x041B, [0xFB, 0x05, UInt8(bitPattern: Int8(level))]) { [weak self] in
            guard let self else { return }
            after(readBackDelay, "bass") { self.query(0x0124) }
        }
    }

    /// Every write plays a prompt in the earbuds, so call this when the slider is released
    public func setAlertVolume(_ level: Int) {
        state.alertVolume = level
        write(0x0427, [UInt8(clamping: level)]) { [weak self] in
            guard let self else { return }
            after(readBackDelay, "alert") { self.query(0x0130) }
        }
    }

    public func setGesture(_ gesture: GestureKind, on part: BudPart, to action: GestureAction) {
        var slots = state.gestures.filter { $0.device == part.rawValue && $0.act == gesture.rawValue && $0.button != 6 }
        if slots.isEmpty { slots = [GestureSlot(device: part.rawValue, button: 1, act: gesture.rawValue, function: 0)] }
        // One entry per frame: some firmware stores only the first
        for var slot in slots {
            slot.function = action.rawValue
            if let index = state.gestures.firstIndex(where: { $0.device == slot.device && $0.button == slot.button && $0.act == slot.act }) {
                state.gestures[index] = slot
            } else {
                state.gestures.append(slot)
            }
            write(0x0401, [1, slot.device, slot.button, slot.act, slot.function]) { [weak self] in
                guard let self else { return }
                after(readBackDelay, "gestures") { self.readGestures() }
            }
        }
    }

    public func setHoldCycle(_ cycle: HoldCycle, on part: BudPart) {
        // Fewer than two modes is nothing to step through
        guard cycle.count >= 2, part != .chargingCase else { return }
        state.holdCycle[part] = cycle
        write(0x0404, [0x02, part == .left ? 0x03 : 0x04, cycle.rawValue]) { [weak self] in
            guard let self else { return }
            after(readBackDelay, "gestures") { self.readGestures() }
        }
    }

    public func setFinding(_ on: Bool) {
        isFinding = on
        write(0x0400, [on ? 1 : 0]) {}
    }

    public enum DeviceAction: UInt8, Sendable { case connect = 1, disconnect, forget }

    public func perform(_ action: DeviceAction, on device: ConnectedDevice) {
        write(0x0429, [action.rawValue] + device.address) { [weak self] in
            guard let self else { return }
            after(.milliseconds(1200), "devices") { self.query(0x0112) }
        }
    }
}
