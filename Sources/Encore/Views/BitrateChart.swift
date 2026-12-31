import Charts
import SwiftUI

/// The last minute of a stream, one sample a second and the newest last
struct BitrateLog: Equatable {
    let samples: [Double]

    /// The seconds before the sound first starts are recorded as zeros; they aren't part of the stream
    init(_ history: [Double]) { samples = Array(history.drop { $0 == 0 }) }

    /// The scale never changes, so equal rates always look equal
    static let scale = 0.0...1000.0
    static let ages = -(HiResAudio.historyLength - 1)...0

    var latest: Double { samples.last ?? 0 }
    var average: Double { samples.isEmpty ? 0 : samples.reduce(0, +) / Double(samples.count) }
    var lowest: Double { samples.min() ?? 0 }
    var highest: Double { samples.max() ?? 0 }

    func rate(at age: Int) -> Double? {
        let index = samples.count - 1 + age
        return samples.indices.contains(index) ? samples[index] : nil
    }

    var spokenSummary: String {
        "Now \(latest.wholeKbps) kilobits per second, average \(average.wholeKbps), lowest \(lowest.wholeKbps)"
    }
}

extension Double {
    var wholeKbps: String { formatted(.number.precision(.fractionLength(0))) }
}

/// The line itself, drawn as one path: a chart that rebuilt its marks every second would keep the processor busy all day
private struct BitrateLine: View {
    @Environment(\.palette) private var palette
    let log: BitrateLog
    /// The empty space above the top of the scale
    var headroom: CGFloat = 0

    var body: some View {
        Canvas { context, size in
            let step = size.width / CGFloat(HiResAudio.historyLength - 1)
            let points = log.samples.enumerated().map { index, rate in
                CGPoint(x: size.width - step * CGFloat(log.samples.count - 1 - index), y: Self.y(rate, height: size.height, headroom: headroom))
            }
            guard let first = points.first, let last = points.last, points.count > 1 else { return }
            var line = Path()
            line.addLines(points)
            var area = line
            area.addLine(to: CGPoint(x: last.x, y: size.height))
            area.addLine(to: CGPoint(x: first.x, y: size.height))
            area.closeSubpath()
            context.fill(area, with: .linearGradient(Gradient(colors: [palette.signal.opacity(0.14), palette.signal.opacity(0)]),
                                                     startPoint: CGPoint(x: 0, y: points.map(\.y).min() ?? 0), endPoint: CGPoint(x: 0, y: size.height)))
            context.stroke(line, with: .color(palette.signal), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
    }

    static func y(_ rate: Double, height: CGFloat, headroom: CGFloat) -> CGFloat {
        height - (height - headroom) * min(rate / BitrateLog.scale.upperBound, 1)
    }
}

/// The scale is fixed, so only the live layer over it is redrawn as samples arrive
struct BitrateChart: View {
    @Environment(\.palette) private var palette
    var limit: Double?

    private static let headroom: CGFloat = 20

    var body: some View {
        Chart {
            if let limit {
                RuleMark(y: .value("Limit", limit))
                    .foregroundStyle(palette.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .annotation(position: .top, alignment: .leading, spacing: 4) {
                        Text("Limit \(limit.wholeKbps)").font(.detail).foregroundStyle(palette.secondary)
                    }
            }
        }
        .chartXScale(domain: BitrateLog.ages)
        // Room above the scale for the label of a limit at its very top
        .chartYScale(domain: BitrateLog.scale, range: .plotDimension(endPadding: Self.headroom))
        .chartYAxis {
            AxisMarks(position: .trailing, values: [0, 300, 600, 900]) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(palette.hairline)
                AxisValueLabel(horizontalSpacing: 8).font(.detail.monospacedDigit()).foregroundStyle(palette.secondary)
            }
        }
        .chartXAxis {
            AxisMarks(values: [BitrateLog.ages.lowerBound, BitrateLog.ages.upperBound]) { mark in
                AxisValueLabel(anchor: mark.index == 0 ? .topLeading : .topTrailing, collisionResolution: .disabled, horizontalSpacing: 0, verticalSpacing: 8) {
                    Text(mark.index == 0 ? "\(HiResAudio.historyLength) s ago" : "Now").font(.detail).foregroundStyle(palette.secondary)
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let frame = proxy.plotFrame { Live(headroom: Self.headroom).frame(geometry[frame]) }
            }
        }
    }

    private struct Live: View {
        @Environment(AppModel.self) private var model
        let headroom: CGFloat

        var body: some View {
            if let log = model.hiRes.log {
                BitrateLine(log: log, headroom: headroom)
                    .overlay { Crosshair(log: log, headroom: headroom) }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Bit rate over the last minute")
                    .accessibilityValue(log.spokenSummary)
            }
        }
    }
}

/// The same line without axes, for a tile
struct BitrateSparkline: View {
    let log: BitrateLog

    var body: some View {
        BitrateLine(log: log)
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Bit rate over the last minute")
            .accessibilityValue(log.spokenSummary)
    }
}

/// Follows the pointer and stays put while samples move under it
private struct Crosshair: View {
    @Environment(\.palette) private var palette
    let log: BitrateLog
    let headroom: CGFloat
    @State private var age: Int?

    private static let width: CGFloat = 88

    var body: some View {
        GeometryReader { geometry in
            Color.clear.contentShape(.rect)
                .onContinuousHover { phase in
                    // No width yet while the page is still coming in
                    guard case .active(let point) = phase, geometry.size.width > 0 else { return age = nil }
                    let share = point.x / geometry.size.width - 1
                    age = min(max(Int((share * Double(HiResAudio.historyLength - 1)).rounded()), BitrateLog.ages.lowerBound), BitrateLog.ages.upperBound)
                }
            if let age, let rate = log.rate(at: age) {
                let x = geometry.size.width * (1 + CGFloat(age) / CGFloat(HiResAudio.historyLength - 1))
                let y = BitrateLine.y(rate, height: geometry.size.height, headroom: headroom)
                ZStack {
                    palette.secondary.frame(width: 1, height: geometry.size.height).position(x: x, y: geometry.size.height / 2)
                    Circle().fill(palette.signal).stroke(palette.well, lineWidth: 2).frame(width: 9, height: 9).position(x: x, y: y)
                    // At the top, unless the line itself is up there
                    readout(rate, age)
                        .position(x: min(max(x, Self.width / 2), geometry.size.width - Self.width / 2), y: y > 52 ? 20 : geometry.size.height - 28)
                }
                .allowsHitTesting(false)
            }
        }
    }

    private func readout(_ rate: Double, _ age: Int) -> some View {
        VStack(spacing: 0) {
            Text("\(rate.wholeKbps) kbps").font(.tile)
            Text(age == 0 ? "Now" : "\(-age) s ago").font(.detail).foregroundStyle(palette.secondary)
        }
        .monospacedDigit()
        .frame(width: Self.width, height: 40)
        .background(palette.tile, in: .rect(cornerRadius: 8, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(palette.hairline) }
    }
}

private extension View {
    func frame(_ rect: CGRect) -> some View { frame(width: rect.width, height: rect.height).offset(x: rect.minX, y: rect.minY) }
}
