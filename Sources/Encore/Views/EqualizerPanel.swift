import EncoreCore
import SwiftUI

struct EqualizerTile: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette

    var body: some View {
        let custom = model.state.customPresets?.first { $0.id == model.state.preset }
        let builtIn = EncoAir5Pro.presets.first { $0.id == model.state.preset }
        VStack(alignment: .leading, spacing: 16) {
            TileTitle(title: "Equalizer", detail: custom?.name ?? builtIn?.name ?? "Not read yet")
            Group {
                if let custom {
                    EQSketch(preset: custom).animation(.settle, value: custom.bands).frame(maxHeight: 232)
                } else if let builtIn {
                    VStack(spacing: 12) {
                        Image(systemName: builtIn.symbol).font(.system(size: 40, weight: .light)).accessibilityHidden(true)
                        Text(builtIn.detail).font(.body).multilineTextAlignment(.center)
                    }
                    .foregroundStyle(palette.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(Metrics.inset)
        .allowsHitTesting(false)
    }
}

private extension EncoAir5Pro.BuiltInPreset {
    var symbol: String {
        switch id {
        case 1: "hifispeaker"
        case 2: "music.microphone"
        default: "music.note"
        }
    }
}

struct EqualizerPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @State private var renaming: EQPreset?
    @State private var newName = ""

    private var custom: [EQPreset] { model.state.customPresets ?? [] }
    private var selected: EQPreset? { custom.first { $0.id == model.state.preset } }
    private var canCreate: Bool { model.state.customPresets != nil && custom.count < EncoAir5Pro.customPresetLimit }

    /// The first three are the earbuds' own
    private var choice: Binding<Int> {
        Binding {
            selected != nil ? 3 : EncoAir5Pro.presets.firstIndex { $0.id == model.state.preset } ?? -1
        } set: { index in
            if index < 3 { model.buds.select(preset: EncoAir5Pro.presets[index].id) } else if let first = custom.first { model.buds.select(preset: first.id) } else { create() }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Sound", selection: choice) {
                Text("Ultimate").tag(0)
                Text("Bass").tag(1)
                Text("Vocals").tag(2)
                Text("Custom").tag(3)
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.large).buttonSizing(.flexible)
            .reveal(0)

            Group {
                if let selected {
                    VStack(spacing: 8) {
                        HStack {
                            menu(for: selected)
                            Spacer()
                            Button("Reset") { model.buds.save(selected.flat) }
                                .buttonStyle(.quiet)
                                .disabled(selected == selected.flat)
                                .accessibilityLabel("Reset every band to 0")
                        }
                        EqualizerView(preset: selected) { model.buds.save($0) }
                    }
                } else {
                    fixedSound
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.opacity)
            .reveal(1)

            BassRow().reveal(2)
        }
        .animation(Motion.out, value: selected == nil)
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") {
                let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                if var preset = renaming, !name.isEmpty {
                    preset.name = name
                    model.buds.save(preset)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func menu(for selected: EQPreset) -> some View {
        Menu {
            ForEach(custom) { preset in
                Toggle(preset.name, isOn: Binding(get: { preset.id == selected.id }, set: { _ in model.buds.select(preset: preset.id) }))
            }
            Divider()
            Button("New", action: create).disabled(!canCreate)
            Button("Rename…") { newName = selected.name; renaming = selected }
            Button("Delete", role: .destructive) { model.buds.delete(selected) }
        } label: {
            HStack(spacing: 6) { Text(selected.name); Image(systemName: "chevron.down").imageScale(.small) }
        }
        .menuStyle(.button).buttonStyle(.quiet).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Custom sound, \(selected.name)")
    }

    /// The earbuds never report the curves of their own sounds, so there is none to draw
    @ViewBuilder private var fixedSound: some View {
        if let sound = EncoAir5Pro.presets.first(where: { $0.id == model.state.preset }) {
            VStack(spacing: 0) {
                Image(systemName: sound.symbol).font(.system(size: 48, weight: .light)).foregroundStyle(palette.secondary)
                    .frame(height: 64).accessibilityHidden(true)
                Text(sound.name).font(.heading).padding(.top, 12)
                Text("\(sound.detail).\nIts curve is fixed in the earbuds.").font(.body).foregroundStyle(palette.secondary)
                    .multilineTextAlignment(.center).lineSpacing(2).padding(.top, 4)
                if canCreate { Button("New custom sound", action: create).buttonStyle(.quiet).padding(.top, 20) }
            }
            .id(sound.id)
        } else {
            Text("Waiting for the earbuds to report their sound.").font(.body).foregroundStyle(palette.secondary)
        }
    }

    private func create() {
        guard canCreate else { return }
        let taken = Set(custom.map(\.name))
        let name = (1...).lazy.map { "Custom \($0)" }.first { !taken.contains($0) }!
        model.buds.createPreset(name: name, bands: EncoAir5Pro.customBands.map { EQBand(frequency: $0, gain: 0) })
    }
}

private extension EQPreset {
    var flat: EQPreset {
        var preset = self
        for index in bands.indices { preset.bands[index].gain = 0 }
        return preset
    }
}

private struct BassRow: View {
    @Environment(AppModel.self) private var model
    @State private var level = 0.0
    @State private var isDragging = false

    var body: some View {
        let isOn = model.state.features[.bassBoost] == true
        Well {
            Row(title: "Bass boost") {
                if isOn {
                    Slider(value: $level, in: -5...5, step: 1) { Text("Bass boost level") } onEditingChanged: { editing in
                        isDragging = editing
                        if !editing { model.buds.setBass(level: Int(level)) }
                    }
                    .labelsHidden().frame(maxWidth: 220).disabled(model.state.bassLevel == nil)
                    Text(Int(level).signed).font(.body.monospacedDigit()).frame(width: 26, alignment: .trailing)
                }
                Toggle("Bass boost", isOn: Binding(get: { isOn }, set: { model.buds.set(.bassBoost, $0) })).toggleStyle(.switch).controlSize(.small).labelsHidden()
            }
        }
        .animation(Motion.out, value: isOn)
        .onChange(of: model.state.bassLevel, initial: true) { if !isDragging { level = Double(model.state.bassLevel ?? 0) } }
    }
}
