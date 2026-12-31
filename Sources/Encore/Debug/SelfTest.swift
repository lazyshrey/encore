#if DEBUG
import AppKit
import EncoreCore
import Engine
import Foundation

/// `--selftest <file>`: changes each quiet setting on real earbuds, checks what they report back, and restores it.
/// Leaves out what makes a sound in the ear (find, prompt volume) and what drops the link (hi-res, spatial, devices).
@MainActor
enum SelfTest {
    static func runIfAsked(_ model: AppModel) {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "--selftest"), index + 1 < arguments.count else { return }
        let url = URL(fileURLWithPath: arguments[index + 1])
        let writes = arguments.contains("--write")
        Task {
            var lines: [String] = []
            func note(_ line: String) {
                lines.append(line)
                try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            }
            let buds = model.buds
            try? await Task.sleep(for: .seconds(4))
            model.connect()
            for _ in 0..<80 where !buds.isReady { try? await Task.sleep(for: .milliseconds(250)) }
            guard buds.isReady else { note("FAIL not ready, connection \(model.connection)"); return quit() }
            let original = buds.state
            note("ORIGINAL \(describe(original))")
            if arguments.contains("--hires") { return await hiRes(model, note: note, pictures: url.deletingLastPathComponent()) }
            guard writes else { return quit() }

            /// Makes the change, forgets nothing, and re-reads everything so the answer is the earbuds' own
            @MainActor func check(_ name: String, _ change: () -> Void, _ holds: () -> Bool) async {
                change()
                try? await Task.sleep(for: .milliseconds(1500))
                let problem = buds.problem
                await withCheckedContinuation { done in buds.refresh { done.resume() } }
                note("\(holds() && problem == nil ? "ok  " : "FAIL") \(name)\(problem.map { " (\($0))" } ?? "")")
                buds.clearProblem()
            }

            for mode in NoiseMode.allCases { await check("noise \(mode)", { buds.setNoise(mode) }, { buds.state.noise == mode }) }
            if let noise = original.noise { await check("restore noise", { buds.setNoise(noise) }, { buds.state.noise == noise }) }
            for preset in EncoAir5Pro.presets {
                await check("preset \(preset.name)", { buds.select(preset: preset.id) }, { buds.state.preset == preset.id })
            }
            if let customs = original.customPresets, customs.count < EncoAir5Pro.customPresetLimit {
                let bands = zip(EncoAir5Pro.customBands, [3, 2, 1, 0, -1, -2, 0, 1, 2, 3]).map { EQBand(frequency: $0, gain: $1) }
                await check("create preset", { buds.createPreset(name: "Encore test", bands: bands) },
                            { buds.state.customPresets?.contains { $0.name == "Encore test" && $0.bands == bands } == true })
                if var mine = buds.state.customPresets?.first(where: { $0.name == "Encore test" }) {
                    mine.bands[0].gain = -4
                    await check("edit preset", { buds.save(mine) }, { buds.state.customPresets?.first { $0.id == mine.id }?.bands == mine.bands })
                    await check("delete preset", { buds.delete(mine) }, { buds.state.customPresets == customs })
                }
            }
            if let preset = original.preset { await check("restore preset", { buds.select(preset: preset) }, { buds.state.preset == preset }) }
            if let bass = original.bassLevel {
                let other = bass == 5 ? 4 : bass + 1
                await check("bass \(other)", { buds.setBass(level: other) }, { buds.state.bassLevel == other })
                await check("restore bass", { buds.setBass(level: bass) }, { buds.state.bassLevel == bass })
            }
            for feature in [Feature.wearDetection, .bassBoost, original.gameFeature] {
                guard let was = original.features[feature] else { note("--   \(feature) not reported"); continue }
                await check("\(feature) \(!was)", { buds.set(feature, !was) }, { buds.state.features[feature] == !was })
                await check("restore \(feature)", { buds.set(feature, was) }, { buds.state.features[feature] == was })
            }
            if let was = original.action(.triple, on: .left) {
                let other: GestureAction = was == .next ? .previous : .next
                await check("triple tap left \(other)", { buds.setGesture(.triple, on: .left, to: other) }, { buds.state.action(.triple, on: .left) == other })
                await check("restore triple tap", { buds.setGesture(.triple, on: .left, to: was) }, { buds.state.action(.triple, on: .left) == was })
            }
            if let was = original.holdCycle[.left] {
                let other: HoldCycle = was == .all ? [.cancelling, .transparency] : .all
                await check("hold cycle", { buds.setHoldCycle(other, on: .left) }, { buds.state.holdCycle[.left] == other })
                await check("restore hold cycle", { buds.setHoldCycle(was, on: .left) }, { buds.state.holdCycle[.left] == was })
            }
            let now = buds.state
            let same = now.noise == original.noise && now.preset == original.preset && now.customPresets == original.customPresets
                && now.bassLevel == original.bassLevel && now.features == original.features && now.gestures == original.gestures
                && now.holdCycle == original.holdCycle && now.alertVolume == original.alertVolume
            note(same ? "ALL SETTINGS BACK TO THE ORIGINAL" : "DIFFERS NOW \(describe(now))")
            quit()
        }
    }

    /// Quitting inside a task would block the main queue the hand-back runs on
    private static func quit() { RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } } }

    /// Hi-res on, then the switch off and on several times; ends with it off
    private static func hiRes(_ model: AppModel, note: (String) -> Void, pictures: URL) async {
        let audio = model.hiRes
        func output() -> String { AudioOutput.current.flatMap(AudioOutput.uid) ?? "?" }
        func wait(_ name: String, _ seconds: Int, _ holds: () -> Bool) async {
            let start = Date()
            while !holds(), Date().timeIntervalSince(start) < Double(seconds) { try? await Task.sleep(for: .milliseconds(100)) }
            note("\(holds() ? "ok  " : "FAIL") \(name) after \(String(format: "%.1f", Date().timeIntervalSince(start))) s, \(audio.phase), output \(output().hasSuffix(":output") ? "earbuds" : output())")
        }
        if !audio.isWanted { audio.setOn(true) }
        await wait("streaming", 30) { audio.phase == .streaming }
        try? await Task.sleep(for: .seconds(8))
        note("     \(audio.stream.map { "\($0)" } ?? "no stream") bitrate \(audio.bitrate), codec by the earbuds \(model.buds.state.codec?.name ?? "?")")
        model.page = .hiRes
        try? await Task.sleep(for: .seconds(2))
        Snapshot.save(to: pictures.appendingPathComponent("live-hires.png").path)
        if ProcessInfo.processInfo.arguments.contains("--quality"), let full = model.buds.state.features[.hiRes] {
            for value in [!full, full] {
                model.setFullQuality(value)
                await wait("quality switch \(value): link restarts", 15) { audio.phase != .streaming }
                await wait("stream resumes", 40) { audio.phase == .streaming }
                await wait("settings back", 25) { model.buds.isReady && model.buds.state.features[.hiRes] == value }
            }
        }
        // The settings channel has to be open at every switch: it once kept the old link up and macOS never got its audio back
        for round in 1...4 {
            await wait("round \(round): settings channel open", 20) { model.buds.isReady }
            audio.setOn(false)
            await wait("round \(round): off, sound back in the earbuds", 45) { audio.phase == .off && ![VirtualDeviceUID, "BuiltInSpeakerDevice"].contains(output()) }
            await wait("round \(round): settings back", 20) { model.buds.isReady }
            note("     codec by the earbuds \(model.buds.state.codec?.name ?? "?")")
            if round == 4 { break }
            audio.setOn(true)
            await wait("round \(round): on again", 30) { audio.phase == .streaming || audio.phase == .ready }
        }
        note("QUITTING")
        quit()
    }

    private static func describe(_ s: BudsState) -> String {
        """
        product \(s.productID.map { String($0, radix: 16) } ?? "?") firmware \(s.firmware ?? "?") codec \(s.codec?.name ?? "?")
          battery \(s.battery.map { "\($0.key)=\($0.value.level)\($0.value.isCharging ? "+" : "")" }.sorted()) wear \(s.wear.map { "\($0.key)=\($0.value)" }.sorted())
          noise \(s.noise.map(\.rawValue) ?? "?") level \(s.cancellingLevel) smart \(s.smartLevel.map(\.rawValue) ?? "?")
          features \(s.features.map { "\($0.key)=\($0.value)" }.sorted())
          preset \(s.preset.map(String.init) ?? "?") customs \(s.customPresets.map { $0.map { "\($0.id):\($0.name):\($0.bands.map { "\($0.frequency)=\($0.gain)" })" }.description } ?? "?") bass \(s.bassLevel.map(String.init) ?? "?") alert \(s.alertVolume.map(String.init) ?? "?")
          gestures \(s.gestures.map { "\($0.device).\($0.button).\($0.act)=\($0.function)" })
          hold \(s.holdCycle.map { "\($0.key)=\($0.value.rawValue)" }.sorted()) devices \(s.devices.count)
        """
    }
}
#endif
