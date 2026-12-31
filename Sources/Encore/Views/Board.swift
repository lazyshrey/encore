import EncoreCore
import SwiftUI

/// Tiles that open in place: a tile's own surface grows into the panel, so it is always clear where you are
struct Board: View {
    @Environment(AppModel.self) private var model
    @Namespace private var space

    var body: some View {
        ZStack {
            if model.page == .earbuds { tiles.transition(.opacity) } else { Panel(page: model.page, space: space).id(model.page).zIndex(1).transition(.asymmetric(insertion: .identity, removal: .opacity)) }
        }
        .overlay(alignment: .bottom) { ProblemNote().padding(.bottom, 16) }
    }

    private var tiles: some View {
        VStack(spacing: Metrics.gap) {
            Tile(page: .noise, index: 0, space: space) { NoiseTile() }.frame(height: 152)
            HStack(spacing: Metrics.gap) {
                Tile(page: .equalizer, index: 1, space: space) { EqualizerTile() }
                Tile(page: .hiRes, index: 2, space: space) { HiResTile() }
            }
            .frame(maxHeight: .infinity)
            HStack(spacing: Metrics.gap) {
                Tile(page: .controls, index: 3, space: space) { SummaryTile(page: .controls, detail: touch) }
                Tile(page: .devices, index: 4, space: space) { SummaryTile(page: .devices, detail: devices) }
            }
            .frame(height: 72)
        }
    }

    private var touch: String {
        let hold = model.state.action(.hold, on: .left)
        return hold.map { $0 == .none ? "Hold does nothing" : "Hold for \($0.title.lowercased())" } ?? "Taps, holds and slides"
    }

    private var devices: String {
        let names = model.state.devices.filter(\.isConnected).map(\.name)
        return names.isEmpty ? "None connected" : names.formatted(.list(type: .and))
    }
}

private struct Tile<Content: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let page: Page
    let index: Int
    let space: Namespace.ID
    @ViewBuilder let content: Content
    @State private var isHovered = false

    var body: some View {
        // The whole tile opens; the controls on it sit above that button and keep their own clicks
        ZStack {
            Button { model.page = page } label: {
                Rectangle().fill(palette.tile)
                    .overlay(.primary.opacity(isHovered ? 0.03 : 0))
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open \(page.title.lowercased())")
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .concentric(fill: palette.tile)
        .matchedGeometryEffect(id: page, in: space)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovered)
        .reveal(index)
    }
}

/// A tile's name, and what it is set to
struct TileTitle: View {
    @Environment(\.palette) private var palette
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.tile)
            Text(detail).font(.body).foregroundStyle(palette.secondary).lineLimit(1).contentTransition(.opacity)
        }
        .allowsHitTesting(false)
    }
}

private struct SummaryTile: View {
    @Environment(\.palette) private var palette
    let page: Page
    let detail: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: page.symbol).font(.system(size: 18)).frame(width: 26)
            TileTitle(title: page.title, detail: detail)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.secondary)
        }
        .padding(.horizontal, Metrics.inset)
        .frame(maxHeight: .infinity)
        .allowsHitTesting(false)
    }
}

private struct Panel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let page: Page
    let space: Namespace.ID

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button { model.page = .earbuds } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(.quietRound)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel("Back")
                Text(page.title).font(.heading)
            }
            .reveal(0)
            Group {
                switch page {
                case .noise: NoisePanel()
                case .equalizer: EqualizerPanel()
                case .hiRes: HiResPanel()
                case .controls: TouchPanel()
                case .devices: DevicesPanel()
                case .settings: SettingsPanel()
                case .earbuds: EmptyView()
                }
            }
            .padding([.horizontal, .bottom], Metrics.inset - Metrics.corner)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(Metrics.corner)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .concentric(fill: palette.tile)
        .matchedGeometryEffect(id: page, in: space)
    }
}

private struct ProblemNote: View {
    @Environment(AppModel.self) private var model

    private var text: String? {
        switch model.buds.problem {
        case .needsBudInEar: "Put an earbud in your ear to change noise control."
        case .refused(0x0403, 2): "Start playing something, then try again."
        case .refused: "The earbuds didn't accept that change."
        case .noAnswer, nil: nil
        }
    }

    var body: some View {
        ZStack {
            if let text {
                Text(text).font(.body.weight(.medium)).padding(.horizontal, 16).padding(.vertical, 10)
                    .glassEffect(.regular, in: .capsule)
                    .transition(.offset(y: 16).combined(with: .opacity))
                    .task(id: text) {
                        try? await Task.sleep(for: .seconds(5))
                        model.buds.clearProblem()
                    }
            }
        }
        .animation(Motion.out, value: text)
    }
}
