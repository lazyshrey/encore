import EncoreCore
import SwiftUI

/// Ten faders and the curve through them. One stroke across the plot sets every band it passes
struct EqualizerView: View {
    let preset: EQPreset
    let commit: (EQPreset) -> Void
    @Environment(\.palette) private var palette
    @State private var stroke: EQPreset?
    @State private var lastPoint: CGPoint?
    @State private var isZeroing = false
    @State private var hovered: Int?
    @State private var active = 0
    @State private var usesKeys = false
    @FocusState private var isFocused: Bool

    private static let gutter: CGFloat = 44

    var body: some View {
        let shown = stroke ?? preset
        GeometryReader { geometry in
            let plot = CGRect(x: Self.gutter, y: 28, width: geometry.size.width - Self.gutter, height: geometry.size.height - 64)
            let scale = EQScale(shown, in: plot)
            ZStack(alignment: .topLeading) {
                grid(scale)
                Faders(gains: Gains(shown), scale: scale, preset: shown, highlighted: highlighted, hasFocusRing: isFocused && usesKeys)
                    .animation(stroke == nil ? .settle : .spring(duration: 0.12), value: Gains(shown))
            }
            .contentShape(Path(plot.insetBy(dx: 0, dy: -16)))
            .onContinuousHover { phase in
                if case .active(let point) = phase { hovered = scale.band(at: point.x) } else { hovered = nil }
            }
            .gesture(drawing(on: scale))
        }
        .sensoryFeedback(trigger: stroke) { old, new in old != nil && new != nil ? .alignment : nil }
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        // Reached with Tab, the band shows its ring; clicked, it already has the pointer on it
        .onChange(of: isFocused) { if isFocused, NSEvent.pressedMouseButtons == 0 { usesKeys = true } }
        .onMoveCommand(perform: move)
        .accessibilityRepresentation {
            ForEach(preset.bands.indices, id: \.self) { index in
                Slider(value: Binding(get: { Double(preset.bands[index].gain) }, set: { set(Int($0), at: index) }),
                       in: Double(preset.minimum)...Double(preset.maximum), step: 1) { Text("\(preset.bands[index].frequency) hertz") }
                    .accessibilityValue("\(preset.bands[index].gain) decibels")
            }
        }
    }

    private var highlighted: Int? { stroke != nil || (isFocused && usesKeys) ? active : hovered }

    private func grid(_ scale: EQScale) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach([preset.maximum, 0, preset.minimum], id: \.self) { gain in
                let y = scale.y(Double(gain))
                Rectangle().fill(gain == 0 ? palette.secondary.opacity(0.5) : palette.hairline)
                    .frame(width: scale.plot.width, height: 1)
                    .position(x: scale.plot.midX, y: y)
                Text("\(gain.signed) dB")
                    .frame(width: Self.gutter, alignment: .leading)
                    .position(x: Self.gutter / 2, y: y)
            }
            let base = scale.plot.maxY + 26
            Text("Hz").frame(width: Self.gutter, alignment: .leading).position(x: Self.gutter / 2, y: base)
            ForEach(preset.bands.indices, id: \.self) { index in
                Text(preset.bands[index].label).position(x: scale.x(index), y: base)
            }
        }
        .font(.detail.monospacedDigit())
        .foregroundStyle(palette.secondary)
    }

    // MARK: Input

    private func drawing(on scale: EQScale) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { drag in
                guard !isZeroing else { return }
                usesKeys = false
                active = scale.band(at: drag.location.x)
                var next = stroke ?? preset
                if stroke == nil, NSApp.currentEvent?.clickCount == 2 {
                    isZeroing = true
                    next.bands[active].gain = 0
                } else {
                    // A fast stroke skips bands between two events: they take the height of the line across them
                    let from = lastPoint ?? drag.location
                    let first = scale.band(at: from.x)
                    for index in min(first, active)...max(first, active) where index != first || first == active {
                        let share = index == active ? 1 : (scale.x(index) - from.x) / (drag.location.x - from.x)
                        next.bands[index].gain = scale.gain(at: from.y + (drag.location.y - from.y) * share)
                    }
                }
                lastPoint = drag.location
                stroke = next
            }
            .onEnded { _ in
                if let stroke, stroke != preset { commit(stroke) }
                stroke = nil
                lastPoint = nil
                isZeroing = false
            }
    }

    private func move(_ direction: MoveCommandDirection) {
        usesKeys = true
        switch direction {
        case .left: active = max(active - 1, 0)
        case .right: active = min(active + 1, preset.bands.count - 1)
        case .up: set(preset.bands[active].gain + 1, at: active)
        case .down: set(preset.bands[active].gain - 1, at: active)
        @unknown default: break
        }
    }

    private func set(_ gain: Int, at index: Int) {
        var next = preset
        next.bands[index].gain = min(max(gain, preset.minimum), preset.maximum)
        if next != preset { commit(next) }
    }
}

/// Everything that moves with the gains, drawn from the same animated values so a thumb never leaves the curve
private struct Faders: View, Animatable {
    var gains: Gains
    let scale: EQScale
    let preset: EQPreset
    let highlighted: Int?
    let hasFocusRing: Bool
    @Environment(\.palette) private var palette

    var animatableData: Gains {
        get { gains }
        set { gains = newValue }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(preset.bands.indices, id: \.self) { index in
                Capsule().fill(palette.hairline)
                    .frame(width: 4, height: scale.plot.height + 4)
                    .position(x: scale.x(index), y: scale.plot.midY)
            }
            EQCurve(gains: gains, scale: scale)
            ForEach(preset.bands.indices, id: \.self) { index in
                let isHighlighted = highlighted == index
                Thumb(hasFocusRing: isHighlighted && hasFocusRing)
                    .overlay {
                        Text("\(preset.bands[index].gain.signed) dB")
                            .font(.detail.weight(.medium).monospacedDigit())
                            .fixedSize()
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background {
                                Capsule().fill(palette.tile)
                                    .overlay { Capsule().strokeBorder(palette.hairline) }
                                    .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
                            }
                            .offset(y: -24)
                            .opacity(isHighlighted ? 1 : 0)
                            .animation(.easeOut(duration: 0.12), value: isHighlighted)
                    }
                    .position(x: scale.x(index), y: scale.y(gains[index]))
                    .zIndex(isHighlighted ? 1 : 0)
            }
        }
    }
}

private struct Thumb: View {
    let hasFocusRing: Bool
    @Environment(\.palette) private var palette

    var body: some View {
        Circle().fill(.white)
            .overlay { Circle().strokeBorder(.black.opacity(0.08), lineWidth: 0.5) }
            .shadow(color: .black.opacity(0.28), radius: 2, y: 1)
            .background { if hasFocusRing { Circle().fill(palette.signal.opacity(0.5)).padding(-4) } }
            .frame(width: 18, height: 18)
    }
}

/// The curve with a faint fill towards the 0 line
private struct EQCurve: View {
    let gains: Gains
    let scale: EQScale
    @Environment(\.palette) private var palette

    var body: some View {
        let points = gains.values.indices.map { CGPoint(x: scale.x($0), y: scale.y(gains[$0])) }
        let zero = scale.y(0)
        ZStack {
            Path { path in
                path.addMonotoneCurve(through: points, in: scale.plot)
                path.addLine(to: CGPoint(x: scale.plot.maxX, y: zero))
                path.addLine(to: CGPoint(x: scale.plot.minX, y: zero))
                path.closeSubpath()
            }
            .fill(palette.signal.opacity(0.1))
            Path { $0.addMonotoneCurve(through: points, in: scale.plot) }
                .stroke(palette.signal, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
    }
}

/// The shape of a sound at a glance: the curve and its 0 line, nothing to grab
struct EQSketch: View, Animatable {
    let preset: EQPreset
    private var gains: Gains
    @Environment(\.palette) private var palette

    init(preset: EQPreset) {
        self.preset = preset
        gains = Gains(preset)
    }

    var animatableData: Gains {
        get { gains }
        set { gains = newValue }
    }

    var body: some View {
        GeometryReader { geometry in
            let scale = EQScale(preset, in: CGRect(origin: .zero, size: geometry.size).insetBy(dx: 0, dy: 1))
            Rectangle().fill(palette.secondary.opacity(0.5))
                .frame(height: 1)
                .position(x: scale.plot.midX, y: scale.y(0))
            EQCurve(gains: gains, scale: scale)
        }
        .accessibilityElement()
        .accessibilityLabel("Curve")
        .accessibilityValue(preset.bands.map { "\($0.frequency) hertz \($0.gain)" }.joined(separator: ", "))
    }
}

// MARK: Geometry

/// Where bands and gains sit in a plot
private struct EQScale {
    let plot: CGRect
    private let count: Int
    private let minimum: Double
    private let maximum: Double

    init(_ preset: EQPreset, in plot: CGRect) {
        self.plot = plot
        count = preset.bands.count
        minimum = Double(preset.minimum)
        maximum = Double(preset.maximum)
    }

    func x(_ index: Int) -> CGFloat { plot.minX + plot.width * (CGFloat(index) + 0.5) / CGFloat(count) }
    func y(_ gain: Double) -> CGFloat { plot.minY + plot.height * (maximum - gain) / (maximum - minimum) }
    func band(at x: CGFloat) -> Int { plot.width <= 0 ? 0 : min(max(Int((x - plot.minX) / plot.width * CGFloat(count)), 0), count - 1) }
    func gain(at y: CGFloat) -> Int { Int(min(max(maximum - (y - plot.minY) / plot.height * (maximum - minimum), minimum), maximum).rounded()) }
}

private extension Path {
    /// Cubic between evenly spaced points that never passes above or below its neighbours, level out to the plot's edges
    mutating func addMonotoneCurve(through points: [CGPoint], in plot: CGRect) {
        guard let first = points.first, let last = points.last else { return }
        let rises = zip(points, points.dropFirst()).map { $1.y - $0.y }
        // The mean of the slopes on both sides, at most twice the gentler one, and level at a peak or a dip
        let inner = zip(rises, rises.dropFirst()).map { $0 * $1 > 0 ? copysign(min(abs($0 + $1) / 2, 2 * abs($0), 2 * abs($1)), $0) : 0 }
        let slopes = [0] + inner + [0]
        move(to: CGPoint(x: plot.minX, y: first.y))
        addLine(to: first)
        for index in rises.indices {
            let start = points[index], end = points[index + 1]
            let third = (end.x - start.x) / 3
            addCurve(to: end, control1: CGPoint(x: start.x + third, y: start.y + slopes[index] / 3),
                     control2: CGPoint(x: end.x - third, y: end.y - slopes[index + 1] / 3))
        }
        addLine(to: CGPoint(x: plot.maxX, y: last.y))
    }
}

// MARK: Animation

/// The gains of every band, animated together
struct Gains: VectorArithmetic {
    fileprivate(set) var values: [Double] = []

    fileprivate init(_ preset: EQPreset) { values = preset.bands.map { Double($0.gain) } }
    private init(_ values: [Double]) { self.values = values }

    subscript(index: Int) -> Double { index < values.count ? values[index] : 0 }

    static var zero: Gains { Gains([]) }
    static func + (left: Gains, right: Gains) -> Gains { merge(left, right, +) }
    static func - (left: Gains, right: Gains) -> Gains { merge(left, right, -) }
    mutating func scale(by factor: Double) { values = values.map { $0 * factor } }
    var magnitudeSquared: Double { values.reduce(0) { $0 + $1 * $1 } }

    private static func merge(_ left: Gains, _ right: Gains, _ combine: (Double, Double) -> Double) -> Gains {
        Gains((0..<max(left.values.count, right.values.count)).map { combine(left[$0], right[$0]) })
    }
}

/// Moves the bands that changed one after another
private struct Settle: CustomAnimation {
    let steps: [Animation]

    func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? {
        guard let change = value as? Gains else { return steps[0].animate(value: value, time: time, context: &context) }
        var result = change
        var isMoving = false
        let changed = change.values.indices.filter { change[$0] != 0 }
        for (step, index) in zip(steps, changed) {
            var own = context
            guard let moved = step.animate(value: value, time: time, context: &own) as? Gains else { continue }
            result.values[index] = moved[index]
            isMoving = true
        }
        return isMoving ? result as? V : nil
    }
}

extension Animation {
    @MainActor static var settle: Animation { Animation(Settle(steps: EncoAir5Pro.customBands.indices.map { Motion.stagger($0) })) }
}

private extension EQBand {
    var label: String { frequency >= 1000 ? "\(frequency / 1000)k" : "\(frequency)" }
}

extension Int {
    /// With its sign, except for 0
    var signed: String { formatted(.number.sign(strategy: .always(includingZero: false))) }
}
