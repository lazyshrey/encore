import EncoreCore
import SwiftUI

/// One board: the earbuds on the left, everything they do on the right
struct MainWindow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    @State private var scene = StageScene()

    /// Without earbuds there is nothing to control, so the case has the window to itself
    private var showsBoard: Bool { model.isConnected || model.page == .settings }

    var body: some View {
        let palette = Palette(model.theme, scheme)
        HStack(spacing: Metrics.gap) {
            StageTile(scene: scene)
                .frame(maxWidth: showsBoard ? 340 : .infinity)
            if showsBoard {
                Board().frame(maxWidth: .infinity).transition(.opacity)
            }
        }
        .padding(Metrics.gap)
        .background(palette.canvas)
        .background(WindowChrome())
        .ignoresSafeArea()
        .frame(minWidth: 900, minHeight: 560)
        .environment(\.palette, palette)
        .tint(palette.signal)
        .animation(Motion.out, value: showsBoard)
        .animation(Motion.out, value: model.page)
        .animation(.easeInOut(duration: 0.35), value: model.theme)
    }
}

private struct StageTile: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let scene: StageScene

    private var shot: StageScene.Shot {
        guard model.isConnected else { return .stowed }
        return switch model.page {
        case .noise: .single
        case .controls: .stem(model.selectedBud)
        case .equalizer: .inside
        case .earbuds, .hiRes, .devices, .settings: .pair
        }
    }

    /// Where the ground is, as a share of the height
    private var ground: Double {
        switch shot {
        case .stowed: 0.585
        case .pair, .inside: 0.62
        case .single, .stem: 0.70
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let height = geometry.size.height
            ZStack(alignment: .top) {
                Ellipse().fill(.black.opacity(0.28))
                    .frame(width: shot == .stowed ? height * 0.32 : shot == .pair || shot == .inside ? 200 : 90, height: 14)
                    .blur(radius: 13)
                    .position(x: geometry.size.width / 2, y: height * ground)
                StageView(scene: scene, shot: shot, finish: model.finish)
                if model.isConnected {
                    Status().padding(Metrics.inset).frame(maxHeight: .infinity, alignment: .bottom).transition(.opacity)
                } else {
                    Connect().padding(.top, height * 0.585 + 40).transition(.opacity)
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: Metrics.corner) {
                Link(destination: repositoryURL) { Icon("github", size: 15) }
                    .buttonStyle(.quietRound)
                    .help("Encore on GitHub")
                    .accessibilityLabel("Encore on GitHub")
                Button { model.page = model.page == .settings ? .earbuds : .settings } label: { Image(systemName: "gearshape") }
                    .buttonStyle(.quietRound)
                    .keyboardShortcut(",")
                    .help("Settings")
                    .accessibilityLabel("Settings")
            }
            .padding(Metrics.corner)
        }
        .concentric(fill: palette.stage)
    }
}

private struct Status: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Enco Air5 Pro").font(.heading)
                Text("Connected").font(.body).foregroundStyle(palette.stageSecondary)
            }
            HStack(spacing: 20) {
                BatteryGauge(part: .left)
                BatteryGauge(part: .chargingCase)
                BatteryGauge(part: .right)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Shared by the window and the menu bar panel
struct BatteryGauge: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let part: BudPart

    private var name: String { part == .left ? "Left" : part == .right ? "Right" : "Case" }

    var body: some View {
        let battery = model.state.battery[part]
        let level = battery?.level ?? 0
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text(name).foregroundStyle(palette.stageSecondary)
                if battery?.isCharging == true { Image(systemName: "bolt.fill").imageScale(.small).foregroundStyle(.green) }
            }
            .font(.detail)
            Text(battery.map { "\($0.level)%" } ?? "Unknown")
                .font(.system(size: battery == nil ? 13 : 20, weight: .semibold)).monospacedDigit()
                .contentTransition(.numericText(value: Double(level)))
                .frame(height: 24)
            Capsule().fill(.primary.opacity(0.14))
                .overlay(alignment: .leading) {
                    GeometryReader { Capsule().fill(level <= 20 ? Color.red : .primary.opacity(0.85)).frame(width: $0.size.width * Double(level) / 100) }
                }
                .frame(height: 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(Motion.out, value: battery)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name) battery")
        .accessibilityValue(battery.map { "\($0.level) percent\($0.isCharging ? ", charging" : "")" } ?? "Unknown until the lid is open")
        .help(battery == nil ? "Open the lid to read this" : "")
    }
}

private struct Connect: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 8) {
            Text(title).font(.system(size: 22, weight: .semibold))
            Text(detail).font(.body).foregroundStyle(palette.stageSecondary).multilineTextAlignment(.center).frame(maxWidth: 400)
            action.buttonStyle(.glassProminent).controlSize(.large).padding(.top, 10)
        }
    }

    private var title: String {
        switch model.connection {
        case .connecting: "Connecting"
        case .notPaired: "Pair your earbuds"
        case .blocked: "Another app has the controls"
        case .bluetoothDenied: "Allow Bluetooth"
        default: "Open the case"
        }
    }

    private var detail: String {
        switch model.connection {
        case .connecting: "Reading the settings stored in your earbuds."
        case .notPaired: "Hold the button on the case until its light blinks, then pair them in Bluetooth settings."
        case .blocked: "Close HeyMelody on your phone. The earbuds share their settings with one app at a time."
        case .bluetoothDenied: "Encore reads battery and settings over Bluetooth. Turn it on under Privacy & Security."
        default: "Encore connects when the earbuds are nearby."
        }
    }

    @ViewBuilder private var action: some View {
        switch model.connection {
        case .notPaired: Button("Open Bluetooth settings") { open("com.apple.BluetoothSettings") }
        case .bluetoothDenied: Button("Open Privacy settings") { open("com.apple.preference.security?Privacy_Bluetooth") }
        default: Button("Connect") { model.connect() }.disabled(model.connection == .connecting)
        }
    }

    private func open(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:\(pane)") { NSWorkspace.shared.open(url) }
    }
}

/// An empty toolbar moves the window's buttons in from the corner, and gives the window its rounder corners
private struct WindowChrome: NSViewRepresentable {
    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            guard let window, window.toolbar == nil else { return }
            window.toolbar = NSToolbar()
            window.toolbarStyle = .unified
            window.titlebarSeparatorStyle = .none
        }
    }

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {}
}
