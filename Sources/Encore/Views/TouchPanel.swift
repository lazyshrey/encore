import EncoreCore
import SwiftUI

extension GestureKind {
    var title: String {
        switch self {
        case .single: "Tap"
        case .double: "Double tap"
        case .triple: "Triple tap"
        case .hold: "Hold"
        case .slide: "Slide"
        }
    }
}

extension GestureAction {
    var title: String {
        switch self {
        case .none: "Nothing"
        case .playPause: "Play or pause"
        case .assistant: "Voice assistant"
        case .previous: "Previous track"
        case .next: "Next track"
        case .volume: "Volume"
        case .noiseControl: "Noise control"
        case .switchTrack: "Switch track"
        case .lowLatency: "Low latency"
        }
    }
}

struct TouchPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette

    var body: some View {
        @Bindable var model = model
        let part = model.selectedBud
        let hasCycle = model.state.action(.hold, on: part) == .noiseControl
        VStack(alignment: .leading, spacing: 16) {
            Picker("Earbud", selection: $model.selectedBud) {
                Text("Left").tag(BudPart.left)
                Text("Right").tag(BudPart.right)
            }
            .pickerStyle(.segmented).controlSize(.large).buttonSizing(.flexible).labelsHidden()
            .frame(width: 200)
            .reveal(0)

            Well {
                ForEach(GestureKind.allCases, id: \.self) { gesture in
                    VStack(spacing: 0) {
                        row(gesture, part)
                        if gesture == .hold, hasCycle { cycle(part).transition(.opacity) }
                    }
                    .clipped()
                }
            }
            .animation(Motion.out, value: hasCycle)
            .reveal(1)
        }
    }

    private func row(_ gesture: GestureKind, _ part: BudPart) -> some View {
        Row(title: gesture.title) {
            Picker(gesture.title, selection: Binding(get: { model.state.action(gesture, on: part) ?? .none },
                                                     set: { model.buds.setGesture(gesture, on: part, to: $0) })) {
                ForEach(EncoAir5Pro.actions(for: gesture), id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden().buttonSizing(.flexible).frame(width: 160).tint(.primary)
        }
    }

    private func cycle(_ part: BudPart) -> some View {
        HStack(spacing: 16) {
            Text("Switches between").foregroundStyle(palette.secondary)
            Spacer(minLength: 0)
            mode(.cancelling, "Cancelling", part)
            mode(.off, "Off", part)
            mode(.transparency, "Transparency", part)
        }
        .font(.body)
        .padding(.horizontal, 12)
        .frame(height: 32)
        .padding(.bottom, 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Hold switches between")
    }

    private func mode(_ mode: HoldCycle, _ name: String, _ part: BudPart) -> some View {
        let current = model.state.holdCycle[part] ?? .all
        // Two modes is the least there is to switch between
        let isNeeded = current.contains(mode) && current.count <= 2
        return Toggle(isOn: Binding(get: { current.contains(mode) }, set: {
            model.buds.setHoldCycle($0 ? current.union(mode) : current.subtracting(mode), on: part)
        })) { Text(name).foregroundStyle(Color(nsColor: .labelColor)) }
        .toggleStyle(.checkbox)
        .disabled(isNeeded)
        .help(isNeeded ? "Keep at least two" : "")
    }
}
