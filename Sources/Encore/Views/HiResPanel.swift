import Engine
import EncoreCore
import SwiftUI

struct HiResTile: View {
    @Environment(AppModel.self) private var model
    private var hiRes: HiResAudio { model.hiRes }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                TileTitle(title: "Hi-res audio", detail: hiRes.summary)
                Spacer(minLength: 8)
                HiResSwitch()
            }
            .padding([.horizontal, .top], Metrics.inset)
            Group {
                if let log = hiRes.log {
                    VStack(alignment: .leading, spacing: 16) {
                        RateFigure(log: log).padding(.horizontal, Metrics.inset)
                        // Runs to the tile's edges, which clip it
                        BitrateSparkline(log: log).padding(.bottom, Metrics.inset)
                    }
                    .padding(.top, 20)
                } else {
                    HiResStatus().padding(.horizontal, Metrics.inset).padding(.bottom, 36)
                }
            }
            .allowsHitTesting(false)
            .transition(.opacity)
        }
        .animation(Motion.out, value: hiRes.log == nil)
    }
}

extension HiResAudio {
    /// Nothing to draw until sound has been sent within the last minute
    var log: BitrateLog? {
        let log = BitrateLog(isLive ? history : phase == .off ? mac.history : [])
        return log.samples.isEmpty ? nil : log
    }

    /// The most the chosen quality sends. From 96 kHz the adaptive one follows a limit only the earbuds know
    var limit: Double? {
        guard let stream, let preset = A2DPCodec.codec(id: .lhdcV5)?.presets.first(where: { $0.identifier == quality }),
              !preset.isAdaptive || stream.sampleRate < 96000 else { return nil }
        return preset.kbps(atSampleRate: stream.sampleRate)
    }

    var summary: String {
        switch phase {
        case .streaming, .ready:
            stream.map { "\($0.codec), \(($0.sampleRate / 1000).formatted(.number.precision(.fractionLength(0...1)))) kHz, \($0.bits)-bit" } ?? "On"
        case .connecting: "Connecting"
        case .installing: "Installing"
        case .waiting: "Waiting for the earbuds"
        case .stopping: "Handing back to macOS"
        case .failed: "Couldn't start"
        case .off:
            mac.latest == nil ? "Off" : (["Off", receivedCodec()] + [mac.sampleRate.map { "\(($0 / 1000).formatted(.number.precision(.fractionLength(0...1)))) kHz" }]).compactMap(\.self).joined(separator: ", ")
        }
    }

    var explanation: String {
        switch phase {
        case .streaming: "Starting the stream."
        case .ready: "Play something to start."
        case .connecting: "The sound drops out for a few seconds while Encore connects."
        case .installing: "Enter your password to add the audio device. This happens once."
        case .waiting: "Streaming starts when the earbuds connect."
        case .stopping: "Your earbuds return to macOS in a few seconds."
        case .failed(let problem): problem.message
        case .off: "Play something to see the bit rate macOS uses, or turn this on for LHDC V5 in 24-bit."
        }
    }

    var symbol: String {
        switch phase {
        case .streaming, .ready, .off: "waveform"
        case .connecting, .waiting, .stopping: "earbuds"
        case .installing: "lock"
        case .failed: "exclamationmark.triangle"
        }
    }
}

struct HiResSwitch: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Toggle("Hi-res audio", isOn: Binding(get: { model.hiRes.isOn }, set: { model.hiRes.setOn($0) }))
            .toggleStyle(.switch).labelsHidden()
            .disabled(model.hiRes.phase == .stopping || model.hiRes.phase == .installing)
    }
}

/// What is going on while there is no stream to show
private struct HiResStatus: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: model.hiRes.symbol).font(.system(size: 28)).foregroundStyle(palette.secondary).frame(height: 32).accessibilityHidden(true)
            Text(model.hiRes.explanation).font(.body).foregroundStyle(palette.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 320)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct RateFigure: View {
    @Environment(\.palette) private var palette
    let log: BitrateLog

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            // Holds the width of the widest rate in view, so the unit stays where it is
            Text(log.highest < 999.5 ? "000" : "0,000").hidden()
                .overlay(alignment: .leading) { Text(log.latest.wholeKbps).fixedSize() }
                .font(.figure)
            Text("kbps").font(.body).foregroundStyle(palette.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Bit rate")
        .accessibilityValue("\(log.latest.wholeKbps) kilobits per second")
    }
}

struct HiResPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    private var hiRes: HiResAudio { model.hiRes }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Well { Row(title: hiRes.summary) { HiResSwitch() } }.reveal(0)

            Monitor()
                .frame(height: 292)
                .concentric(gap: 10, fill: palette.well)
                .reveal(1)

            Well {
                Row(title: "Quality") {
                    Picker("Quality", selection: Binding(get: { hiRes.quality }, set: { hiRes.setQuality($0) })) {
                        ForEach(hiRes.qualities) { Text($0.name).tag($0.id) }
                    }
                    .labelsHidden().fixedSize().tint(.primary)
                }
                if model.state.features[.hiRes] != nil {
                    SwitchRow(title: "Extended range", detail: "Turns 3D audio off, and the earbuds reconnect",
                              isAvailable: hiRes.isLive || model.state.features[.hiRes] == true,
                              isOn: Binding(get: { model.state.features[.hiRes] == true }, set: { model.setFullQuality($0) }))
                }
            }
            .reveal(2)
            Text(hiRes.phase == .off ? "With this off, macOS streams to the earbuds itself. The graph shows the bit rate it reports."
                 : "The earbuds' microphone is off while this is on. Turn it off before a call.")
                .font(.detail).foregroundStyle(palette.secondary).padding(.horizontal, 12).reveal(3)
        }
    }
}

/// The stream as it runs, or why there is none
private struct Monitor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    private var hiRes: HiResAudio { model.hiRes }

    var body: some View {
        ZStack {
            if let log = hiRes.log {
                VStack(spacing: 12) {
                    HStack(alignment: .lastTextBaseline, spacing: 16) {
                        RateFigure(log: log)
                        Spacer(minLength: 0)
                        if let report = hiRes.phase == .off ? hiRes.mac.latest : nil {
                            statistic("Resent", "\(report.resent.formatted(.number.precision(.fractionLength(0))))%")
                            statistic("Signal", "\(report.signal) dBm")
                        } else {
                            statistic("Average", "\(log.average.wholeKbps) kbps")
                            statistic("Lowest", "\(log.lowest.wholeKbps) kbps")
                        }
                    }
                    BitrateChart(limit: hiRes.limit)
                }
                .padding(12)
                .transition(.opacity)
            } else {
                VStack(spacing: 16) {
                    HiResStatus().fixedSize(horizontal: false, vertical: true)
                    action.buttonStyle(.glassProminent).controlSize(.large)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity)
            }
        }
        .animation(Motion.out, value: hiRes.log == nil)
        .animation(Motion.out, value: hiRes.phase)
    }

    private func statistic(_ title: String, _ value: String) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(title).font(.detail).foregroundStyle(palette.secondary)
            Text(value).font(.body.monospacedDigit())
        }
        .frame(minWidth: 72, alignment: .trailing)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var action: some View {
        switch hiRes.phase {
        case .off: Button("Turn on") { hiRes.setOn(true) }
        case .failed(.blueBloomRunning): Button("Quit Blue Bloom") { hiRes.quitBlueBloom() }
        // A failed install also cleared the wish to have this on, which retrying alone wouldn't restore
        case .failed(.installCancelled), .failed(.installFailed): Button("Try again") { hiRes.setOn(true) }
        case .failed: Button("Try again") { hiRes.retry() }
        default: EmptyView()
        }
    }
}
