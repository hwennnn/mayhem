import AppKit
import MayhemCore

/// Packaged timing trial. The camera is real and sees this synthetic window only.
/// The button values come from a clock, never NSEvent or generated input.
@MainActor
enum FastClickTrial {
    private enum Closure: String { case release, down, alreadyGone }

    static func run(store: ContentStore) async throws {
        guard ScreenCapture.permission == .granted else { throw CocoaError(.fileReadNoPermission) }
        let scene = MockPicker.Scene.picker(names: ["Eureka", "Goliath", "Recursion"])
        let stage = Stage(scene: scene, backdrop: .busy)
        defer { stage.close() }
        let feed = Feed(poll: {
            let payload = FakeGame.payload(champion: "Ahri", level: 7, mode: "KIWI",
                                           gameTime: ProcessInfo.processInfo.systemUptime)
            return LiveFetch(state: LiveClient.parse(payload), outcome: .ok)
        }, source: StageSource(stage: stage, realCapture: true), simulation: true)
        let model = AppModel(store: store, log: DiagnosticsLog(), icons: IconCache(store: nil), feed: feed)
        let overlay = OverlayController(model: model)
        var down = Double.infinity, up = Double.infinity
        var ticks = 0, first = 0.0, last = 0.0, peak = 0.0
        var presentation = -1, delivery = -1
        model.fixtureButton = { place in
            let t = ProcessInfo.processInfo.systemUptime
            ticks += 1
            if t >= down && t < up {
                if first == 0 { first = t }
                last = t
                return (1, CGPoint(x: place.frame.midX, y: place.frame.midY))
            }
            return (0, CGPoint(x: place.frame.midX, y: place.frame.midY))
        }
        model.fixtureTiming = { pts, delay in
            presentation = Int((pts * 1000).rounded())
            delivery = Int((delay * 1000).rounded())
            peak = max(peak, ProcessUsage.memoryMB())
        }
        defer {
            model.setClickInference(false)
            model.fixtureButton = nil
            model.fixtureTiming = nil
        }
        func wait(_ condition: () -> Bool) async throws {
            let deadline = model.now + 5
            while !condition() {
                guard model.now < deadline else { throw CocoaError(.fileReadUnknown) }
                try await Task.sleep(for: .milliseconds(5))
            }
        }
        func until(_ time: Double) async throws {
            try await Task.sleep(for: .seconds(max(0, time - model.now)), tolerance: .milliseconds(1))
        }
        model.start()
        try await wait { overlay.content?.slots.count == 3 }
        for (enabled, legacy) in [(false, false), (true, true), (true, false), (true, false), (true, true), (false, false)] {
            model.fixtureLegacyWitness = legacy
            model.setClickInference(enabled)
            ticks = 0
            if enabled { try await wait { ticks >= 2 } }
            let t = model.now, cpu = ProcessUsage.cpuSeconds(), count = model.probe.captures
            try await until(t + 3)
            print("idle", enabled, legacy ? "legacy" : "fast", "ticks", ticks, "captures", model.probe.captures - count,
                  "cpuPct", (ProcessUsage.cpuSeconds() - cpu) * 100 / (model.now - t), "MB", ProcessUsage.memoryMB())
        }
        var falseAdds = 0
        for legacy in [true, false] {
            var random = SeededGenerator(seed: 217)
            model.fixtureLegacyWitness = legacy
            let cpu = ProcessUsage.cpuSeconds(), start = model.now
            for mode in [Closure.release, .down, .alreadyGone] {
                for _ in 0..<(mode == .release ? 4 : 1) {
                    for duration in [15, 35, 50, 75, 100, 150].shuffled(using: &random) {
                        model.setClickInference(false)
                        stage.show(scene)
                        ticks = 0
                        down = .infinity
                        first = 0
                        last = 0
                        presentation = -1
                        delivery = -1
                        model.setClickInference(true)
                        try await wait { ticks >= 2 }
                        let onset = model.now + Double(Int.random(in: 15...185, using: &random)) / 1000
                        try await until(onset)
                        if mode != .release {
                            stage.show(.afterPick)
                            if mode == .alreadyGone { try await until(model.now + Double(duration) / 1000) }
                        }
                        down = model.now
                        up = down + Double(duration) / 1000
                        try await until(up)
                        if mode == .release { stage.show(.afterPick) }
                        try await wait { model.state.offer == nil }
                        let found = model.state.inferred == ["ARAM_Goliath"]
                        if (!found || mode != .release) && !model.state.inferred.isEmpty { falseAdds += 1 }
                        print("trial", legacy ? "legacy" : "fast", mode.rawValue, duration, "added", found, "pressDelay", first == 0 ? -1 : Int((first - down) * 1000),
                              "held", Int((last - first) * 1000), "pts", presentation, "delivery", delivery)
                    }
                }
            }
            print("scenario", legacy ? "legacy" : "fast", "seconds", model.now - start,
                  "cpuPct", (ProcessUsage.cpuSeconds() - cpu) * 100 / (model.now - start))
        }
        print("falseAdds", falseAdds, "sampledMB", peak)
        guard falseAdds == 0 else { throw CocoaError(.validationMultipleErrors) }
    }
}
