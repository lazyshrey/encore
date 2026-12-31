import AppKit
import EncoreCore
import Engine
import IOBluetooth
import Observation
import ServiceManagement

/// Where Encore's code lives
let repositoryURL = URL(string: "https://github.com/lazyshrey/encore")!

enum Page: String, CaseIterable, Identifiable {
    case earbuds, noise, equalizer, controls, hiRes, devices, settings
    var id: Self { self }

    var title: String {
        switch self {
        case .earbuds: "Home"
        case .noise: "Noise control"
        case .equalizer: "Equalizer"
        case .controls: "Touch controls"
        case .hiRes: "Hi-res audio"
        case .devices: "Devices"
        case .settings: "Settings"
        }
    }
}

extension Page {
    var symbol: String {
        switch self {
        case .earbuds: "earbuds"
        case .noise: "person.and.background.striped.horizontal"
        case .equalizer: "slider.vertical.3"
        case .controls: "hand.tap"
        case .hiRes: "waveform"
        case .devices: "laptopcomputer.and.iphone"
        case .settings: "gearshape"
        }
    }
}

enum Finish: String, CaseIterable, Identifiable {
    case pearl, black
    var id: Self { self }
    var name: String { self == .pearl ? "Pearl White" : "Matte Black" }
}

@MainActor @Observable
final class AppModel {
    enum Connection: Equatable { case notPaired, disconnected, connecting, connected, blocked, bluetoothDenied }

    private(set) var connection = Connection.disconnected
    var page = Page.earbuds
    var finish: Finish = UserDefaults.standard.string(forKey: "finish").flatMap(Finish.init) ?? .pearl {
        didSet { UserDefaults.standard.set(finish.rawValue, forKey: "finish") }
    }
    var theme: Theme = UserDefaults.standard.string(forKey: "theme").flatMap(Theme.init) ?? .blue {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: "theme") }
    }
    var appearance: Appearance = UserDefaults.standard.string(forKey: "appearance").flatMap(Appearance.init) ?? .system {
        didSet {
            UserDefaults.standard.set(appearance.rawValue, forKey: "appearance")
            NSApp.appearance = appearance.native
        }
    }
    /// Which earbud the touch controls page shows
    var selectedBud = BudPart.left

    let buds = BudsClient()
    let hiRes = HiResAudio()

    @ObservationIgnored private var link: ControlLink?
    @ObservationIgnored private var device: IOBluetoothDevice?
    @ObservationIgnored private var search: Timer?

    var state: BudsState { buds.state }
    var isConnected: Bool { connection == .connected }

    init() {
        buds.log = { BBLogLine($0) }
        hiRes.receivedCodec = { [weak self] in self?.buds.state.codec?.name }
        hiRes.holdControlLink = { [weak self] hold in
            guard let self, let link = self.link else { return }
            if hold { self.buds.linkClosed() }
            link.held = hold
        }
        hiRes.mac.started = { [weak self] in self?.buds.refreshCodec() }
        buds.linkLooksDead = { [weak self] in self?.link?.reopen() }
    }

    func launch() {
        NSApp.appearance = appearance.native
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "--page"), index + 1 < arguments.count, let page = Page(rawValue: arguments[index + 1]) { self.page = page }
        if arguments.contains("--offline") { return }
        findEarbuds()
        search = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if self?.device == nil { self?.findEarbuds() } }
        }
    }

    // MARK: Real earbuds

    private func findEarbuds() {
        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        guard let match = paired.first(where: { $0.name == EncoAir5Pro.name })
            ?? paired.first(where: { $0.name?.localizedCaseInsensitiveContains("Enco Air5 Pro") == true }),
            let address = match.addressString else {
            connection = CBAuthorization.isDenied ? .bluetoothDenied : .notPaired
            return
        }
        device = match
        connection = .disconnected
        let link = ControlLink(address: address, services: EncoAir5Pro.services)
        link.dataHandler = { [weak self] data in MainActor.assumeIsolated { self?.buds.receive(data) } }
        link.stateHandler = { [weak self] state in MainActor.assumeIsolated { self?.linkChanged(state) } }
        buds.send = { [weak link] bytes in link?.send(Data(bytes)) ?? false }
        self.link = link
        link.start()
        hiRes.attach(address: address)
    }

    private func linkChanged(_ state: ControlLinkState) {
        switch state {
        case .absent: connection = .disconnected
        case .opening: connection = .connecting
        case .open: connection = .connected
        case .unavailable: connection = .blocked
        @unknown default: break
        }
        if state == .open { buds.linkOpened() } else { buds.linkClosed() }
    }

    func connect() {
        guard let device, connection == .disconnected || connection == .blocked else { return }
        // A channel that stays refused only opens again on a new Bluetooth link
        let needsNewLink = connection == .blocked
        connection = .connecting
        // Paging blocks for several seconds when the earbuds are off
        nonisolated(unsafe) let target = device
        Task.detached {
            if needsNewLink {
                target.closeConnection()
                try? await Task.sleep(for: .seconds(3))
            }
            let result = target.openConnection()
            if result != kIOReturnSuccess {
                await MainActor.run { if self.connection == .connecting { self.connection = .disconnected } }
            }
        }
    }

    /// The earbuds restart their link to apply this
    func setFullQuality(_ on: Bool) {
        hiRes.expectRestart()
        buds.set(.hiRes, on)
    }

    func disconnect() {
        device?.closeConnection()
    }

    // MARK: App

    var opensAtLogin: Bool {
        get { access(keyPath: \.opensAtLogin); return SMAppService.mainApp.status == .enabled }
        set {
            withMutation(keyPath: \.opensAtLogin) {
                do { if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { BBLogLine("Login item: \(error)") }
            }
        }
    }

    func quit(then done: @escaping () -> Void) {
        link?.stop()
        hiRes.stop(then: done)
    }
}

import CoreBluetooth
enum CBAuthorization {
    static var isDenied: Bool { [.denied, .restricted].contains(CBManager.authorization) }
}

enum Log {
    static let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Encore.log")

    static func start() {
        let manager = FileManager.default
        if let size = try? manager.attributesOfItem(atPath: url.path)[.size] as? Int, size > 4_000_000 { try? manager.removeItem(at: url) }
        if !manager.fileExists(atPath: url.path) { manager.createFile(atPath: url.path, contents: nil) }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        _ = try? handle.seekToEnd()
        let queue = DispatchQueue(label: "encore.log")
        BBLogSetSink { line in
            let time = Date().formatted(.iso8601)
            queue.async { try? handle.write(contentsOf: Data("\(time) \(line)\n".utf8)) }
        }
    }
}
