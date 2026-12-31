import EncoreCore
import SwiftUI

struct DevicesPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @State private var forgetting: ConnectedDevice?

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Well {
                SwitchRow(title: "Connect to two devices", detail: "Switches to whichever starts playing",
                          isAvailable: model.state.features[.dualConnection] != nil,
                          isOn: Binding(get: { model.state.features[.dualConnection] == true }, set: { model.buds.set(.dualConnection, $0) }))
            }
            .reveal(0)
            Well(title: "Your devices") {
                if model.state.devices.isEmpty {
                    Text("Devices you pair with your earbuds appear here.")
                        .font(.body).foregroundStyle(palette.secondary)
                        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading).padding(.horizontal, 12)
                } else {
                    ForEach(model.state.devices) { row($0) }
                }
            }
            .animation(Motion.out, value: model.state.devices)
            .reveal(1)
        }
        .confirmationDialog("Forget \(forgetting?.name ?? "")?", isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } })) {
            Button("Forget", role: .destructive) { if let forgetting { model.buds.perform(.forget, on: forgetting) } }
        } message: {
            Text("To use it again, pair the earbuds there.")
        }
    }

    private func row(_ device: ConnectedDevice) -> some View {
        Row(title: device.name, detail: device.isThisDevice ? "This Mac" : device.isPlaying ? "Playing" : device.isConnected ? "Connected" : "Not connected",
            symbol: icon(device.name)) {
            if !device.isThisDevice, model.state.capabilities.deviceManager {
                let action = device.isConnected ? "Disconnect" : "Connect"
                Button(action) { model.buds.perform(device.isConnected ? .disconnect : .connect, on: device) }
                    .buttonStyle(.quiet)
                    .accessibilityLabel("\(action) \(device.name)")
                Menu {
                    Button("Forget…", role: .destructive) { forgetting = device }
                } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.button).buttonStyle(.quietRound).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("Options for \(device.name)")
            }
        }
    }

    private func icon(_ name: String) -> String {
        let name = name.lowercased()
        if name.contains("pad") || name.contains("tab") { return "ipad" }
        return name.contains("mac") || name.contains("book") || name.contains("laptop") || name.contains("pc") ? "laptopcomputer" : "iphone"
    }
}
