import EncoreCore
import SwiftUI

struct MenuPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let palette = Palette(model.theme, scheme)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                header(palette)
                if model.isConnected {
                    HStack(spacing: 20) {
                        BatteryGauge(part: .left)
                        BatteryGauge(part: .chargingCase)
                        BatteryGauge(part: .right)
                    }
                    NoisePicker()
                    hiRes(palette)
                }
            }
            .padding(Metrics.inset)
            palette.hairline.frame(height: 1).padding(.horizontal, Metrics.inset)
            VStack(spacing: 0) {
                Button("Open Encore") {
                    openWindow(id: "main")
                    NSApp.activate()
                }
                Button("Quit Encore") { NSApp.terminate(nil) }
            }
            .buttonStyle(MenuRow())
            .padding(MenuRow.gap)
        }
        .frame(width: 330)
        .environment(\.palette, palette)
        .environment(\.cornerRadius, 16)
        .tint(palette.signal)
        .animation(Motion.out, value: model.isConnected)
    }

    private func header(_ palette: Palette) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Enco Air5 Pro").font(.tile)
                Text(status).font(.detail).foregroundStyle(palette.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            if !model.isConnected {
                Button("Connect") { model.connect() }.buttonStyle(.glassProminent)
                    .disabled(model.connection != .disconnected && model.connection != .blocked)
            }
        }
    }

    private func hiRes(_ palette: Palette) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Hi-res audio").font(.body)
                Text(model.hiRes.summary).font(.detail).foregroundStyle(palette.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            HiResSwitch().controlSize(.small)
        }
    }

    private var status: String {
        switch model.connection {
        case .connected: "Connected"
        case .connecting: "Connecting"
        case .disconnected: "Not connected"
        case .notPaired: "Not paired with this Mac"
        case .blocked: "Another app has the controls"
        case .bluetoothDenied: "Encore can't use Bluetooth"
        }
    }
}

/// Highlights under the pointer like an item in a system menu
private struct MenuRow: ButtonStyle {
    /// From the panel's edge to the highlight
    static let gap: CGFloat = 6

    func makeBody(configuration: Configuration) -> some View { Item(configuration: configuration) }

    private struct Item: View {
        let configuration: Configuration
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .font(.body)
                .padding(.horizontal, Metrics.inset - MenuRow.gap)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .contentShape(.rect)
                .concentric(gap: MenuRow.gap, fill: .primary.opacity(configuration.isPressed ? 0.16 : isHovered ? 0.1 : 0))
                .onHover { isHovered = $0 }
        }
    }
}
