import EncoreCore
import SwiftUI

struct SettingsPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @State private var alertVolume = 5.0

    private static let fade: CGFloat = 12

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                appearance.reveal(0)
                if model.isConnected { earbuds.reveal(1) }
                general.reveal(2)
                about.reveal(3)
            }
        }
        .scrollIndicators(.never)
        // Rows run on to the panel's own edge at the bottom, and fade out under its title at the top
        .contentMargins(.top, Self.fade, for: .scrollContent)
        .contentMargins(.bottom, Metrics.inset, for: .scrollContent)
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: Self.fade)
                Color.black
            }
        }
        .padding(.top, -Self.fade)
        .padding(.bottom, -Metrics.inset)
    }

    private var appearance: some View {
        @Bindable var model = model
        return Well(title: "Appearance") {
            Row(title: "Theme") { ThemePicker(selection: $model.theme) }
            Row(title: "Appearance") {
                Picker("Appearance", selection: $model.appearance) { ForEach(Appearance.allCases) { Text($0.name).tag($0) } }.menu()
            }
            Row(title: "Earbud colour") {
                Picker("Earbud colour", selection: $model.finish) { ForEach(Finish.allCases) { Text($0.name).tag($0) } }.menu()
            }
        }
    }

    private var isWorn: Bool { model.state.wear.values.contains(.inEar) }

    private var earbuds: some View {
        Well(title: "Earbuds") {
            feature(.wearDetection, "Pause when you take one out")
            feature(.spatial, "3D audio", "Turns extended range off")
            feature(model.state.gameFeature, "Low latency", "Tighter sync, shorter range")
            if model.state.alertVolume != nil {
                Row(title: "Prompt volume") {
                    Slider(value: Binding(get: { alertVolume }, set: { alertVolume = $0.rounded() }), in: 1...10) { Text("Prompt volume") } onEditingChanged: { if !$0 { model.buds.setAlertVolume(Int(alertVolume)) } }
                        .labelsHidden().frame(width: 160)
                        .accessibilityValue("\(Int(alertVolume)) of 10")
                }
                .onChange(of: model.state.alertVolume, initial: true) { alertVolume = Double(model.state.alertVolume ?? 5) }
            }
            Row(title: "Find your earbuds", detail: isWorn ? "Take them out of your ears first. The sound is loud." : "Plays a loud sound") {
                Button(model.buds.isFinding ? "Stop" : "Play sound") { model.buds.setFinding(!model.buds.isFinding) }
                    .buttonStyle(.quiet)
                    .disabled(isWorn && !model.buds.isFinding)
            }
            Row(title: "Connection") {
                Button("Disconnect") { model.disconnect() }.buttonStyle(.quiet)
            }
        }
    }

    private var general: some View {
        @Bindable var model = model
        return Well(title: "General") {
            SwitchRow(title: "Open at login", isOn: $model.opensAtLogin)
            Row(title: "Log") { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Log.url]) }.buttonStyle(.quiet) }
        }
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 8) {
            Well(title: "About") {
                version("Encore", Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown")
                if let firmware = model.state.firmware { version("Earbud firmware", firmware) }
                Row(title: "Source code", detail: "Encore is open source") {
                    Link(destination: repositoryURL) {
                        HStack(spacing: 6) { Icon("github", size: 14); Text("View on GitHub") }
                    }
                    .buttonStyle(.quiet)
                }
            }
            Text("Not affiliated with OPPO.")
                .font(.detail).foregroundStyle(palette.secondary).padding(.horizontal, 12)
        }
    }

    private func version(_ title: String, _ value: String) -> some View {
        Row(title: title) { Text(value).monospacedDigit().foregroundStyle(palette.secondary).textSelection(.enabled) }
    }

    private func feature(_ feature: Feature, _ title: String, _ detail: String? = nil) -> some View {
        SwitchRow(title: title, detail: detail, isAvailable: model.state.features[feature] != nil,
                  isOn: Binding(get: { model.state.features[feature] == true }, set: { model.buds.set(feature, $0) }))
    }
}

private extension Picker {
    func menu() -> some View { pickerStyle(.menu).labelsHidden().buttonSizing(.flexible).frame(width: 160).tint(.primary) }
}

private struct ThemePicker: View {
    @Binding var selection: Theme
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Theme.allCases) { theme in
                let isSelected = theme == selection
                Button { selection = theme } label: {
                    Circle().fill(theme.signal(scheme)).frame(width: 18, height: 18)
                        .padding(4)
                        .overlay { Circle().strokeBorder(.primary, lineWidth: 2).opacity(isSelected ? 1 : 0).scaleEffect(isSelected ? 1 : 0.8) }
                        .contentShape(.circle)
                }
                .buttonStyle(PressStyle())
                .help(theme.name)
                .accessibilityLabel(theme.name)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .animation(Motion.out, value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Theme")
    }
}
