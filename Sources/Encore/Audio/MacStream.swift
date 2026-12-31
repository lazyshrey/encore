import AppKit
import CoreAudio
import Engine
import Observation

/// What macOS sends the earbuds while hi-res is off. bluetoothd writes a report on its stream to the system log every second
/// that sound plays; this reads those lines, so every figure is macOS's own. Administrators may read that log, others see no graph
@MainActor @Observable
final class MacStream {
    struct Report: Equatable, Sendable {
        var kbps: Double
        /// Share of packets the earbuds missed and got again, in percent
        var resent: Double
        var signal: Int

        init?(line: some StringProtocol) {
            guard line.contains("A2DP LinkQualityReport:") else { return nil }
            let text = String(line)
            guard let rate = text.firstMatch(of: #/\brate = +([0-9]+) kbps/#), let kbps = Double(rate.1),
                  let again = text.firstMatch(of: #/ReTx = +([0-9.]+)%/#), let resent = Double(again.1),
                  let strength = text.firstMatch(of: #/RSSI = +(-?[0-9]+)/#), let signal = Int(strength.1) else { return nil }
            self.kbps = kbps
            self.resent = resent
            self.signal = signal
        }

        init(kbps: Double, resent: Double, signal: Int) { self.kbps = kbps; self.resent = resent; self.signal = signal }
    }

    private(set) var history: [Double] = []
    private(set) var latest: Report?
    private(set) var sampleRate: Double?

    /// Asked every second: whether macOS holds the earbuds, and as which device
    @ObservationIgnored var device: () -> AudioObjectID? = { nil }
    /// Sound started: time to ask the earbuds which codec it came in
    @ObservationIgnored var started: () -> Void = {}
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private var reader: Process?
    @ObservationIgnored private var heardAt = Date.distantPast
    @ObservationIgnored private var unseenSince: Date?
    /// The log could not be read; asking again every second would not change that
    @ObservationIgnored private var retryAfter = Date.distantPast

    private static let predicate = #"process == "bluetoothd" AND category == "Server.Audio" AND eventMessage BEGINSWITH "A2DP LinkQualityReport""#

    func start() {
        guard ticker == nil else { return }
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
    }

    private func tick() {
        // The log is only read while someone can see the graph
        let isSeen = NSApp.windows.contains { $0.isVisible && $0.frame.width > 600 && $0.occlusionState.contains(.visible) }
        unseenSince = isSeen ? nil : unseenSince ?? .now
        guard let device = device(), (unseenSince ?? .now).timeIntervalSinceNow > -10 else { return stopReading() }
        if reader == nil, retryAfter < .now { startReading() }
        // A report can come late; three seconds without one means nothing is playing
        let report = heardAt.timeIntervalSinceNow > -3 ? latest : nil
        if report == nil, latest != nil { latest = nil }
        let rate = Self.nominalRate(of: device)
        if rate != sampleRate { sampleRate = rate }
        if report == nil, history.allSatisfy({ $0 == 0 }) {
            if !history.isEmpty { history = [] }
            return
        }
        history.append(report?.kbps ?? 0)
        if history.count > HiResAudio.historyLength { history.removeFirst(history.count - HiResAudio.historyLength) }
    }

    private func startReading() {
        Self.endOrphans()
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        process.arguments = ["stream", "--style", "compact", "--predicate", Self.predicate]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        let lines = LineBuffer()
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            // At its end a pipe stays readable and would call this forever
            guard !data.isEmpty else { return handle.readabilityHandler = nil }
            guard let report = lines.push(data).compactMap({ Report(line: $0) }).last else { return }
            Task { @MainActor in
                guard let self, self.reader != nil else { return }
                let isNew = self.latest == nil
                self.latest = report
                self.heardAt = .now
                if isNew { self.started() }
            }
        }
        process.terminationHandler = { [weak self] ended in
            Task { @MainActor in
                guard let self, self.reader === ended else { return }
                self.reader = nil
                self.retryAfter = .now + 60
                BBLogLine("Reading macOS's stream reports ended (status \(ended.terminationStatus))")
            }
        }
        do { try process.run(); reader = process } catch { retryAfter = .now + 60 }
    }

    func stopReading() {
        let running = reader
        reader = nil
        running?.terminate()
        if latest != nil { latest = nil }
        if !history.isEmpty { history = [] }
    }

    /// A reader whose app crashed lives on under launchd. One with a running app as its parent never matches
    private static func endOrphans() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        process.arguments = ["-P", "1", "-U", "\(getuid())", "-f", "^/usr/bin/log stream .*Server.Audio.*A2DP LinkQualityReport"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }

    private static func nominalRate(of device: AudioObjectID) -> Double? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var rate = 0.0
        var size = UInt32(MemoryLayout<Double>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &rate) == noErr && rate > 0 ? rate : nil
    }
}

/// Cuts what a pipe delivers into whole lines. Only the pipe's own queue touches it
private final class LineBuffer: @unchecked Sendable {
    private var pending = Data()

    func push(_ data: Data) -> [String] {
        pending.append(data)
        guard let end = pending.lastIndex(of: 0x0A) else { return [] }
        let whole = pending[..<end]
        pending = Data(pending[pending.index(after: end)...])
        return whole.split(separator: 0x0A).map { String(decoding: $0, as: UTF8.self) }
    }
}
