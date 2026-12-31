import AppKit
import Engine
import IOBluetooth
import Observation

/// The one switch for hi-res audio: takes the earbuds over from macOS and streams to them with their best codec
@MainActor @Observable
final class HiResAudio {
    enum Phase: Equatable {
        case off
        case installing
        case connecting
        case waiting
        case streaming
        /// Linked with the codec chosen; nothing is playing
        case ready
        case stopping
        case failed(Problem)
    }

    enum Problem: Equatable {
        case blueBloomRunning, installCancelled, installFailed, deviceMissing, busy, noBetterCodec, connectionFailed

        var message: String {
            switch self {
            case .blueBloomRunning: "Blue Bloom is running and holds the earbuds. Quit it to stream from Encore."
            case .installCancelled: "The audio device wasn't installed. Turn this on again and enter your password."
            case .installFailed: "The audio device couldn't be installed. Details are in the log."
            case .deviceMissing: "The audio device didn't appear. Restart your Mac, then turn this on again."
            case .busy: "The earbuds are playing from another device. Pause it there, then try again."
            case .noBetterCodec: "The earbuds offered nothing better than macOS already uses."
            case .connectionFailed: "The earbuds didn't accept the connection. Take them out of the case and try again."
            }
        }
    }

    struct Stream: Equatable {
        var codec: String
        var sampleRate: Double
        var bits: Int
    }

    struct Quality: Identifiable, Equatable {
        var id: Int
        var name: String
    }

    private(set) var phase = Phase.off
    private(set) var stream: Stream?
    private(set) var bitrate = 0.0
    private(set) var history: [Double] = []
    private(set) var isWanted = UserDefaults.standard.bool(forKey: "hiResAudio")
    private(set) var quality: Int
    /// The stream macOS sends itself while this is off
    let mac = MacStream()
    /// The codec the earbuds say they are receiving
    @ObservationIgnored var receivedCodec: () -> String? = { nil }

    /// Closes the app's settings channel while macOS takes the earbuds back, and lets it open again: it would hold the old link up
    @ObservationIgnored var holdControlLink: (Bool) -> Void = { _ in }

    nonisolated static let historyLength = 60
    private static let codec = CodecID.lhdcV5

    @ObservationIgnored private var controller: StreamController?
    @ObservationIgnored private let volume = VolumeSync()
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private var address: String?
    @ObservationIgnored private var run = 0
    /// Set while the earbuds restart their link because of a setting: the stream resumes afterwards instead of waiting for them
    @ObservationIgnored private var restart: (asked: Date, dropped: Date?)?

    init() {
        let saved = UserDefaults.standard.object(forKey: "hiResQuality") as? Int
        quality = saved ?? A2DPCodec.codec(id: Self.codec)?.defaultPresetID ?? 0
    }

    var isOn: Bool { phase != .off && phase != .stopping }
    var isLive: Bool { phase == .streaming || phase == .ready }

    let qualities: [Quality] = (A2DPCodec.codec(id: CodecID.lhdcV5)?.presets ?? []).map { preset in
        Quality(id: preset.identifier, name: preset.isAdaptive ? "Adaptive, up to \(Int(preset.kbps)) kbps" : "\(Int(preset.kbps)) kbps")
    }

    // MARK: Switch

    /// The earbuds this Mac is paired with became known. Resumes what was on at the last quit
    func attach(address: String) {
        guard self.address != address else { return }
        self.address = address
        mac.device = { [weak self] in
            guard let self, self.phase == .off else { return nil }
            return AudioOutput.headphones(address: address)
        }
        mac.start()
        if isWanted { Task { await start(connect: isLinked) } }
    }

    func setOn(_ on: Bool) {
        isWanted = on
        UserDefaults.standard.set(on, forKey: "hiResAudio")
        if on { Task { await start(connect: true) } } else { stop() }
    }

    /// The next loss of the link is the earbuds applying a setting, not someone taking them away
    func expectRestart() {
        guard isLive else { return }
        restart = (.now, nil)
    }

    private func resumeAfterRestart() {
        guard let pending = restart else { return }
        if pending.asked.timeIntervalSinceNow < -40 { return restart = nil }
        guard phase == .waiting else { return }
        guard let dropped = pending.dropped else { return restart = (pending.asked, .now) }
        // Long enough for the new link and the control channel on it
        guard dropped.timeIntervalSinceNow < -7, isLinked else { return }
        restart = nil
        controller?.connectNow()
    }

    func retry() {
        if let controller { controller.connectNow() } else { Task { await start(connect: true) } }
    }

    func quitBlueBloom() {
        let running = blueBloom
        running.forEach { $0.terminate() }
        Task {
            // It hands the earbuds back before it exits
            for _ in 0..<40 where !blueBloom.isEmpty { try? await Task.sleep(for: .milliseconds(250)) }
            await start(connect: true)
        }
    }

    func setQuality(_ id: Int) {
        quality = id
        UserDefaults.standard.set(id, forKey: "hiResQuality")
        controller?.updateOptions(options)
    }

    private var blueBloom: [NSRunningApplication] {
        ["app.bluebloom.BlueBloom", "app.bluebloom", "app.bluebloom.mac"].flatMap(NSRunningApplication.runningApplications(withBundleIdentifier:))
            + NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.lastPathComponent == "BlueBloom.app" }
    }

    private var isLinked: Bool { address.flatMap { IOBluetoothDevice(addressString: $0) }?.isConnected() == true }

    private var options: CodecOptions {
        let options = CodecOptions()
        options.presets = [Self.codec: NSNumber(value: quality)]
        return options
    }

    private func start(connect: Bool) async {
        guard let address, let device = IOBluetoothDevice(addressString: address), controller == nil, phase != .installing, phase != .stopping else { return }
        run += 1
        let thisRun = run
        guard blueBloom.isEmpty else { return phase = .failed(.blueBloomRunning) }
        if !DriverInstaller.isInstalled {
            phase = .installing
            do { try await DriverInstaller.install() } catch {
                isWanted = false
                UserDefaults.standard.set(false, forKey: "hiResAudio")
                return phase = .failed(error as? DriverInstaller.Failure == .cancelled ? .installCancelled : .installFailed)
            }
        }
        phase = .connecting
        VirtualDeviceKeepAlive.start()
        // The audio service needs a moment to publish the device, longer right after an install
        for _ in 0..<60 where AudioOutput.virtualDevice == nil { try? await Task.sleep(for: .milliseconds(250)) }
        guard thisRun == run, isWanted else { return }
        guard AudioOutput.virtualDevice != nil else {
            VirtualDeviceKeepAlive.stop()
            return phase = .failed(.deviceMissing)
        }

        let controller = StreamController(device: device, virtualDevice: true)
        controller.optionsProvider = { [weak self] in MainActor.assumeIsolated { self?.options ?? CodecOptions() } }
        controller.capabilitiesHandler = { codecs in codecs.contains { $0.codec.flatMap(A2DPCodec.codec(id:))?.isPremium == true } }
        controller.statusHandler = { [weak self] status, rate, _ in MainActor.assumeIsolated { self?.changed(to: status, rate: rate) } }
        controller.remoteVolumeHandler = { [weak self] level in MainActor.assumeIsolated { self?.volume.remoteVolumeChanged(level) } }
        controller.remoteOperationHandler = { [weak self] operation, _ in MainActor.assumeIsolated { MediaCommand.handle(operation, volume: self?.volume) } }
        volume.sendVolumeHandler = { [weak controller] level in controller?.setRemoteVolume(level) ?? false }
        self.controller = controller
        if connect { controller.connectNow() } else {
            phase = .waiting
            controller.start()
        }
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
    }

    private func changed(to status: LinkStatus, rate: Double) {
        guard controller != nil, phase != .stopping else { return }
        let wasLive = isLive
        switch status {
        case .connecting: phase = .connecting
        case .streaming: phase = .streaming
        case .idle: phase = .ready
        case .waitingHeadset, .standby, .stopped: phase = .waiting
        case .busy: phase = .failed(.busy)
        case .system: phase = .failed(.noBetterCodec)
        case .failed: phase = .failed(.connectionFailed)
        @unknown default: break
        }
        if isLive, let configuration = controller?.configuration {
            stream = Stream(codec: A2DPCodec.codec(id: configuration.codec)?.displayName ?? configuration.codec.rawValue,
                            sampleRate: configuration.sampleRate, bits: Int(configuration.bitsPerSample))
        } else if !isLive {
            stream = nil
        }
        if isLive, !wasLive { AudioOutput.switchToEngine() }
        if wasLive, !isLive { leaveOutputUnlessBack() }
    }

    /// A short dropout reconnects by itself; only a real disconnect moves the sound elsewhere
    private func leaveOutputUnlessBack() {
        Task {
            try? await Task.sleep(for: .seconds(3))
            if !isLive { AudioOutput.leaveEngine() }
        }
    }

    private func tick() {
        resumeAfterRestart()
        bitrate = phase == .streaming ? controller?.recentKbps ?? 0 : 0
        history.append(bitrate)
        if history.count > Self.historyLength { history.removeFirst(history.count - Self.historyLength) }
    }

    /// Hands the earbuds back to macOS and points the sound at them again
    func stop(then done: (() -> Void)? = nil) {
        if done != nil { mac.stopReading() }
        run += 1
        ticker?.invalidate()
        ticker = nil
        stream = nil
        bitrate = 0
        history = []
        guard let controller else {
            VirtualDeviceKeepAlive.stop()
            phase = .off
            done?()
            return
        }
        let wasLive = isLive
        phase = .stopping
        restart = nil
        VirtualDeviceKeepAlive.pausePlaybackReporting { [weak self] paused, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task {
                    if wasLive { self.holdControlLink(true) }
                    let isBack = wasLive ? await self.giveEarbudsToMac(controller, limit: done == nil ? 36 : 18) : false
                    self.holdControlLink(false)
                    await withCheckedContinuation { stopped in controller.stop { stopped.resume() } }
                    self.controller = nil
                    self.volume.remoteVolumeChanged(-1)
                    // The speakers are the last resort, and what was playing stays paused then
                    if !isBack { AudioOutput.leaveEngine() }
                    VirtualDeviceKeepAlive.stop()
                    self.phase = .off
                    if isBack, paused { MediaCommand.play() }
                    done?()
                    // Turned on again while it was stopping
                    if self.isWanted, done == nil { await self.start(connect: true) }
                }
            }
        }
    }

    /// Drops the engine's link and has macOS make an ordinary one, with sound. Until that is there the sound stays on the
    /// engine's own device, which is silent now, so nothing comes out of the speakers. False when the earbuds don't come back
    private func giveEarbudsToMac(_ controller: StreamController, limit: Double) async -> Bool {
        guard let address, controller.handToSystem(withReason: "hi-res audio turned off") else { return false }
        let start = Date()
        // The device of the old link can still be listed for a moment
        try? await Task.sleep(for: .milliseconds(600))
        while start.timeIntervalSinceNow > -limit {
            if let headphones = AudioOutput.headphones(address: address), AudioOutput.use(headphones) {
                BBLogLine(String(format: "Sound is back in the earbuds through macOS after %.1f s", -start.timeIntervalSinceNow))
                try? await Task.sleep(for: .milliseconds(700))
                return true
            }
            try? await Task.sleep(for: .milliseconds(150))
        }
        BBLogLine("macOS did not get the earbuds back within \(Int(limit)) s")
        return false
    }
}

/// Presses on the earbuds reach the engine while it holds them; this passes them to whatever is playing
@MainActor
enum MediaCommand {
    private typealias Send = @convention(c) (UInt32, CFDictionary?) -> Bool
    private static let send: Send? = {
        guard let library = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY),
              let symbol = dlsym(library, "MRMediaRemoteSendCommand") else { return nil }
        return unsafeBitCast(symbol, to: Send.self)
    }()

    static func play() { _ = send?(0, nil) }

    static func handle(_ operation: UInt8, volume: VolumeSync?) {
        switch AvrcpOperation(rawValue: operation) {
        case .play: _ = send?(0, nil)
        case .pause: _ = send?(1, nil)
        case .stop: _ = send?(3, nil)
        case .forward: _ = send?(4, nil)
        case .backward: _ = send?(5, nil)
        case .volumeUp: volume?.stepVolume(1)
        case .volumeDown: volume?.stepVolume(-1)
        default: break
        }
    }
}
