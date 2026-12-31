import EncoreCore
import SwiftUI

struct NoiseTile: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TileTitle(title: "Noise", detail: model.state.noise?.title ?? "Waiting for the earbuds").padding([.top, .horizontal], Metrics.inset - Metrics.gap)
            NoisePicker(size: .tile)
        }
        .padding(Metrics.gap)
    }
}

extension NoiseMode {
    var title: String {
        switch self {
        case .off: "Off"
        case .transparency: "Transparency"
        case .smart: "Smart cancelling"
        case .high: "High cancelling"
        case .medium: "Medium cancelling"
        case .low: "Low cancelling"
        }
    }
}

/// The three listening modes. Cancelling returns to the level used last
struct NoisePicker: View {
    enum Size { case compact, tile, panel }

    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @FocusState private var focus: ListeningMode?
    @Namespace private var space
    var size = Size.compact

    var body: some View {
        let selected = model.state.noise.map(ListeningMode.init)
        HStack(spacing: 4) {
            ForEach(ListeningMode.allCases, id: \.self) { mode in
                Button { select(mode) } label: { label(mode) }
                    .buttonStyle(SegmentStyle(isSelected: mode == selected))
                    .focused($focus, equals: mode)
                    .matchedGeometryEffect(id: mode, in: space)
                    .accessibilityLabel(mode.title)
                    .accessibilityAddTraits(mode == selected ? .isSelected : [])
            }
        }
        .background { if let selected { Selection().matchedGeometryEffect(id: selected, in: space, isSource: false) } }
        .padding(4)
        .frame(height: height)
        .concentric(gap: size == .panel ? 10 : size == .tile ? Metrics.gap : Metrics.inset, fill: palette.well)
        .onMoveCommand(perform: move)
        .animation(Motion.out, value: selected)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Noise control")
    }

    private func label(_ mode: ListeningMode) -> some View {
        VStack(spacing: size == .panel ? 8 : 4) {
            Image(systemName: mode.symbol).symbolRenderingMode(.monochrome).font(.system(size: symbolSize)).frame(height: symbolSize * 1.2)
            Text(size == .compact ? mode.shortTitle : mode.title)
                .font(size == .compact ? .detail.weight(.medium) : .body.weight(.medium))
                .lineLimit(1)
        }
    }

    private var height: CGFloat? {
        switch size {
        case .compact: 60
        case .tile: nil
        case .panel: 120
        }
    }

    private var symbolSize: CGFloat {
        switch size {
        case .compact: 16
        case .tile: 22
        case .panel: 32
        }
    }

    private func select(_ mode: ListeningMode) {
        guard mode != model.state.noise.map(ListeningMode.init) else { return }
        switch mode {
        case .cancelling: model.buds.setNoise(model.state.cancellingLevel)
        case .off: model.buds.setNoise(.off)
        case .transparency: model.buds.setNoise(.transparency)
        }
    }

    private func move(_ direction: MoveCommandDirection) {
        let modes = ListeningMode.allCases
        guard direction == .left || direction == .right, let focus, let index = modes.firstIndex(of: focus) else { return }
        let next = index + (direction == .right ? 1 : -1)
        guard modes.indices.contains(next) else { return }
        self.focus = modes[next]
        select(modes[next])
    }
}

private enum ListeningMode: CaseIterable {
    case cancelling, off, transparency

    init(_ mode: NoiseMode) { self = mode.isCancelling ? .cancelling : mode == .off ? .off : .transparency }

    var title: String { self == .cancelling ? "Noise cancelling" : shortTitle }

    var shortTitle: String {
        switch self {
        case .cancelling: "Cancelling"
        case .off: "Off"
        case .transparency: "Transparency"
        }
    }

    var symbol: String {
        switch self {
        case .cancelling: "person.and.background.striped.horizontal"
        case .off: "person.fill"
        case .transparency: "person.and.background.dotted"
        }
    }
}

/// Like the system's own selections, neutral while the window is inactive
private struct Selection: View {
    @Environment(\.self) private var environment

    var body: some View {
        Color.clear.concentric(gap: 4, fill: environment.appearsActive ? environment.palette.signal.underWhiteText(environment) : .primary.opacity(0.14))
    }
}

private extension Color {
    /// Darkened, where it has to be, until white text on it reaches 4.5:1
    func underWhiteText(_ environment: EnvironmentValues) -> Color {
        let color = resolve(in: environment)
        let luminance = 0.2126 * color.linearRed + 0.7152 * color.linearGreen + 0.0722 * color.linearBlue
        let scale = min(1, 0.18 / luminance)
        return Color(.sRGBLinear, red: Double(color.linearRed * scale), green: Double(color.linearGreen * scale), blue: Double(color.linearBlue * scale))
    }
}

private struct SegmentStyle: ButtonStyle {
    @Environment(\.appearsActive) private var isActive
    @Environment(\.cornerRadius) private var parent
    let isSelected: Bool
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: max(parent - 4, 6), style: .continuous)
        configuration.label
            .foregroundStyle(isSelected && isActive ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .scaleEffect(configuration.isPressed && !Motion.isReduced ? 0.96 : 1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.primary.opacity(isSelected ? 0 : configuration.isPressed ? 0.1 : isHovered ? 0.05 : 0), in: shape)
            .contentShape(shape)
            .contentShape(.focusEffect, shape)
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.15), value: isHovered)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

struct NoisePanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            NoisePicker(size: .panel).reveal(0)
            ZStack(alignment: .topLeading) {
                if model.state.noise?.isCancelling == true {
                    strength.transition(.opacity)
                } else {
                    supportingText.padding(.horizontal, 12).transition(.opacity)
                }
            }
            .reveal(1)
        }
        .animation(Motion.out, value: model.state.noise)
    }

    private var strength: some View {
        Well(title: "Strength") {
            VStack(alignment: .leading, spacing: 12) {
                Picker("Strength", selection: Binding(get: { model.state.noise }, set: { if let mode = $0 { model.buds.setNoise(mode) } })) {
                    Text("Smart").tag(NoiseMode?.some(.smart))
                    Text("Low").tag(NoiseMode?.some(.low))
                    Text("Medium").tag(NoiseMode?.some(.medium))
                    Text("High").tag(NoiseMode?.some(.high))
                }
                .pickerStyle(.segmented).controlSize(.large).buttonSizing(.flexible).labelsHidden()
                supportingText
            }
            .padding(12)
        }
    }

    private var supportingText: some View {
        Text(detail).font(.body).foregroundStyle(palette.secondary).contentTransition(.opacity)
    }

    private var detail: String {
        switch model.state.noise {
        case .off: "Only the tips block sound. Uses the least battery."
        case .transparency: "Lets your surroundings in, so you can talk with the earbuds in."
        case .smart: "Follows your surroundings\(model.state.smartLevel.map { ". Currently \($0.rawValue)" } ?? "")."
        case .high: "For planes, trains and busy streets."
        case .medium: "For offices and cafés."
        case .low: "For quiet rooms, with the least pressure in your ears."
        case nil: "Waiting for the earbuds to report their mode."
        }
    }
}
