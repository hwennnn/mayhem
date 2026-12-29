import AppKit
import XCTest
@testable import Mayhem
@testable import MayhemCore

final class ClickInferenceTests: XCTestCase {
    private let place = WindowPlace(frame: CGRect(x: -1440, y: 135, width: 1280, height: 720), layer: 0, windowID: 7)
    private let names = ["Eureka", "Heavy Hitter", "Recursion", "Mystic Punch"]

    private func makeRow(_ count: Int = 3, place: WindowPlace? = nil, replacement: String? = nil,
                         heading: Bool = true, exact: Bool = true) -> ClickInference.Row? {
        let centres = WexiSlots.Layout.of(count: count).centres
        let slots = centres.enumerated().map { i, x in
            SlotReading.matched(ReadCard(augmentID: i == 0 ? replacement ?? names[i] : names[i],
                box: CGRect(x: x - 0.05, y: 0.38, width: 0.10, height: 0.03), slot: i))
        }
        return ClickInference.Row(PickerReading(slots: slots, exactTriple: exact, headingVisible: heading),
                                  place: place ?? self.place)
    }

    private func armed(_ row: ClickInference.Row) -> ClickInference {
        var detector = ClickInference()
        detector.see(row, started: 1, now: 1.13)
        XCTAssertNil(detector.target)
        detector.see(row, started: 1.36, now: 1.49)
        XCTAssertEqual(detector.target, row.place)
        return detector
    }

    private func finish(_ detector: inout ClickInference, start: Double = 1.92) -> String? {
        XCTAssertNil(detector.exit(place: place, started: start, now: start + 0.08, closed: false))
        return detector.exit(place: place, started: start + 0.33, now: start + 0.42, closed: true)
    }

    func testEverySlotWithRealReaderAndChangedTitles() async throws {
        let store = try ContentStore.bundled()
        let matcher = NameMatcher(augments: store.augments)
        let combat = MockPicker.render(.afterPick, size: place.frame.size, scale: 1.6)
        let clean = await CardReader.readDetailed(combat, matcher: matcher)
        XCTAssertTrue(clean.stats.cleanExit)
        let ambiguous = MockPicker.render(.combat, size: place.frame.size, scale: 1.6)
        let unclear = await CardReader.readDetailed(ambiguous, matcher: matcher)
        XCTAssertFalse(unclear.stats.cleanExit)
        let board = MockPicker.render(.scoreboard(sentenceAugment: "Eureka", stacked: names), size: place.frame.size)
        let covered = await CardReader.readDetailed(board, matcher: matcher)
        XCTAssertFalse(covered.stats.cleanExit)
        for count in [3, 4] {
            let image = MockPicker.render(.picker(names: Array(names.prefix(count))), size: place.frame.size,
                                          scale: 1.6, backdrop: .calm)
            let read = await CardReader.readDetailed(image, matcher: matcher)
            let reading = try XCTUnwrap(read.reading)
            let row = try XCTUnwrap(ClickInference.Row(reading, place: place), "count \(count), \(reading)")
            XCTAssertEqual(row.ids.count, count)
            for (slot, centre) in row.centres.enumerated() {
                let point = CGPoint(x: place.frame.minX + place.frame.width * centre, y: place.frame.midY)
                var detector = armed(row)
                XCTAssertFalse(detector.sample(buttons: 0, point: nil, at: 1.5))
                XCTAssertTrue(detector.sample(buttons: 1, point: point, at: 1.525))
                XCTAssertFalse(detector.sample(buttons: 1, point: point, at: 1.55))
                XCTAssertFalse(detector.sample(buttons: 0, point: point, at: 1.6))
                detector.see(row, started: 1.53, now: 1.68)
                XCTAssertTrue(detector.changedTitles(in: combat))
                XCTAssertFalse(detector.changedTitles(in: image))
                XCTAssertEqual(finish(&detector), row.ids[slot])

                // Exercise the short path independently of the full OCR witness.
                let band = WexiSlots.titleBand
                let crop = CGRect(x: 0, y: (band.minY * CGFloat(image.height)).rounded(),
                                  width: CGFloat(image.width), height: (band.height * CGFloat(image.height)).rounded())
                let strip = try XCTUnwrap(image.cropping(to: crop))
                let prints = SlotPrint.prints(of: strip, count: count, croppedBand: true)
                var fast = armed(row)
                _ = fast.sample(buttons: 0, point: nil, at: 1.5)
                XCTAssertTrue(fast.sample(buttons: 1, point: point, at: 1.51))
                _ = fast.sample(buttons: 1, point: point, at: 1.53)
                _ = fast.sample(buttons: 0, point: point, at: 1.54)
                fast.witness(.init(presented: 1.525, prints: prints), place: place)
                XCTAssertEqual(finish(&fast), row.ids[slot])
            }
        }
    }

    func testRejectedCandidates() throws {
        let row = try XCTUnwrap(makeRow())
        XCTAssertNil(makeRow(replacement: names[1]))
        XCTAssertNil(makeRow(heading: false))
        XCTAssertNil(makeRow(exact: false))
        let point = CGPoint(x: place.frame.midX, y: place.frame.midY)
        for control in ["hover", "preheld", "border", "rerollButton", "secondary", "drag", "secondClick",
                        "short", "stall", "wrongWindow", "stale", "lateGameplay", "newRow", "occlusion",
                        "persist", "lateExit", "moved", "reset", "four", "tooLong"] {
            var d = armed(row)
            if control != "preheld" { _ = d.sample(buttons: 0, point: nil, at: 1.5) }
            var down = point
            if control == "border" { down.x += 100 }
            if control == "rerollButton" { down.y = place.frame.minY + 100 }
            let buttons = control == "secondary" ? 3 : control == "hover" ? 0 : 1
            _ = d.sample(buttons: buttons, point: down, at: control == "stale" ? 2.3 : 1.525)
            if control != "short" {
                var held = down
                if control == "drag" { held.x += 12 }
                _ = d.sample(buttons: buttons, point: held, at: control == "stall" ? 1.64 : 1.55)
            }
            _ = d.sample(buttons: 0, point: down, at: control == "tooLong" ? 1.91 : 1.60)
            if control == "secondClick" { _ = d.sample(buttons: 1, point: point, at: 1.62) }
            var window = place
            if control == "wrongWindow" { window.windowID += 1 }
            if control == "moved" { window.frame.origin.x += 20 }
            let witness = try XCTUnwrap(makeRow(control == "four" ? 4 : 3, place: window,
                                                replacement: control == "newRow" ? "Other" : nil))
            if control != "lateGameplay" { d.see(witness, started: 1.53, now: 1.7) }
            if control == "reset" { d = ClickInference() }
            if control == "persist" { d.see(row, started: 1.84, now: 1.98) }
            if control == "occlusion" {
                XCTAssertNil(d.exit(place: place, started: 1.86, now: 1.94, closed: false))
                d.see(row, started: 2.18, now: 2.3)
            }
            XCTAssertNil(finish(&d, start: control == "lateExit" ? 2.55 : 1.92), control)
        }
    }

    func testSamplingPhaseAndWitnessMisses() throws {
        let row = try XCTUnwrap(makeRow())
        let point = CGPoint(x: place.frame.midX, y: place.frame.midY)
        for duration in [15, 35, 50, 75, 100, 150] {
            var successes = 0
            for phase in 0..<25 {
                var d = armed(row)
                _ = d.sample(buttons: 0, point: nil, at: 1.5)
                for tick in stride(from: 25, through: 200, by: 25) {
                    let down = tick < phase + 1 + duration
                    _ = d.sample(buttons: down ? 1 : 0, point: point, at: 1.5 + Double(tick) / 1000)
                    if !down { break }
                }
                // Worst-case immediate disappearance on release, 60 ms from sampled down to snapshot.
                if phase + 1 + duration > 85 { d.see(row, started: 1.525, now: 1.72) }
                if finish(&d) != nil { successes += 1 }
            }
            print("click replay durationMs=\(duration) observed=\(successes)/25")
            if duration <= 50 { XCTAssertEqual(successes, 0) }
            if duration >= 100 { XCTAssertEqual(successes, 25) }
        }
    }
}

extension ClickInferenceTests {
    @MainActor
    func testStageMenuVetoConfirmationAndScore() async throws {
        let store = try ContentStore.bundled()
        let stage = Stage(scene: .combat, offscreen: true, backdrop: .busy)
        defer { stage.close() }
        let source = StageSource(stage: stage, realCapture: false)
        let feed = Feed(poll: {
            let game = FakeGame.payload(champion: "Ahri", level: 7, mode: "KIWI",
                                        gameTime: 60)
            return LiveFetch(state: LiveClient.parse(game), outcome: .ok)
        }, source: source, simulation: true)
        let model = AppModel(store: store, log: DiagnosticsLog(), icons: IconCache(store: nil), feed: feed, offscreen: true)
        // Finish Vision before starting the gesture clock.
        let matcher = NameMatcher(augments: store.augments)
        var scenes: [MockPicker.Scene] = [.afterPick]
        for name in ["Goliath", "Heavy Hitter", "Celestial Body"] {
            scenes.append(.picker(names: ["Eureka", name, "Recursion"]))
        }
        var readings: [(MockPicker.Scene, DetailedReading)] = []
        for scene in scenes {
            stage.show(scene)
            let detail = await CardReader.readDetailed(stage.render().image, matcher: matcher)
            if scene == .afterPick {
                XCTAssertTrue(detail.stats.cleanExit)
            } else {
                let reading = try XCTUnwrap(detail.reading)
                let place = try XCTUnwrap(source.place())
                XCTAssertNotNil(ClickInference.Row(reading, place: place))
            }
            readings.append((scene, detail))
        }
        let status = StatusMenu(model: model, openWindow: {})
        var tracker = SessionTracker(pickLevels: store.pickLevels)
        _ = tracker.apiResult(await feed.poll(), now: 0)
        model.apply(tracker.tick(now: 0))
        var time = 0.0
        var button = 0
        var samples = 0
        var candidates: [String] = []
        model.probe.onCandidate = { candidates.append($0) }
        model.fixtureButton = { target in
            samples += 1
            return (button, CGPoint(x: target.frame.midX, y: target.frame.midY))
        }
        func frame(_ scene: MockPicker.Scene, after delay: Double, _ phase: String) throws {
            time += delay
            stage.show(scene)
            let detail = try XCTUnwrap(readings.first { $0.0 == scene }?.1, phase)
            let generation = try XCTUnwrap(tracker.manualRead(now: time).capture, phase)
            let output = tracker.reading(detail.reading, generation: generation, now: time)
            model.stepStage(at: time, reading: detail, output: output)
        }
        func picker(_ name: String) -> MockPicker.Scene {
            .picker(names: ["Eureka", name, "Recursion"])
        }
        try frame(picker("Goliath"), after: 0.01, "disabled")
        XCTAssertNotNil(model.state.offer)
        XCTAssertFalse(model.state.inferClicks)
        XCTAssertFalse(model.sampleStage(at: time))
        XCTAssertEqual(samples, 0)
        model.setClickInference(true)
        func infer(_ name: String, phase: String) throws {
            let scene = picker(name)
            let count = candidates.count
            try frame(scene, after: 0.05, phase)
            try frame(scene, after: 0.22, phase)
            for tick in 1...9 {
                time += 0.025
                button = (3...8).contains(tick) ? 1 : 0
                XCTAssertTrue(model.sampleStage(at: time), "\(phase) sample \(tick)")
                if tick == 4 { try frame(scene, after: 0.005, "\(phase) witness") }
            }
            XCTAssertTrue(model.fixtureReleased, "\(phase) release")
            XCTAssertTrue(model.state.inferred.isEmpty, "\(phase) before exit")
            try frame(.afterPick, after: 0.025, "\(phase) first exit")
            XCTAssertNotNil(model.state.offer, "\(phase) first exit")
            XCTAssertEqual(candidates.count, count, "\(phase) premature candidate")
            try frame(.afterPick, after: 0.22, "\(phase) second exit")
            XCTAssertNil(model.state.offer, "\(phase) close")
            XCTAssertEqual(candidates.count, count + 1, "\(phase) completed candidate")
        }
        try infer("Goliath", phase: "initial")
        XCTAssertEqual(model.state.inferred, ["ARAM_Goliath"])
        XCTAssertTrue(model.state.confirmed.isEmpty)
        try frame(picker("Heavy Hitter"), after: 0.05, "bonus")
        XCTAssertEqual(model.state.scores["ARAM_HeavyHitter"]?.context, 2, "missing inferred bonus")
        func act(_ name: String) throws {
            let root = NSMenu()
            status.menuNeedsUpdate(root)
            let choices = try XCTUnwrap(root.item(withTitle: "Inferred picks (1)")?.submenu)
            let index = choices.indexOfItem(withTitle: name)
            guard index >= 0 else { return XCTFail("missing correction action: \(name)") }
            choices.performActionForItem(at: index)
        }
        model.rejectInference("ARAM_Goliath", session: UUID())
        XCTAssertEqual(model.state.inferred.count, 1)
        try act("Remove Goliath")
        XCTAssertTrue(model.state.inferred.isEmpty)
        XCTAssertEqual(model.state.scores["ARAM_HeavyHitter"]?.context, 0)
        try infer("Goliath", phase: "veto")
        XCTAssertEqual(candidates, ["ARAM_Goliath", "ARAM_Goliath"])
        XCTAssertTrue(model.state.inferred.isEmpty)
        try infer("Celestial Body", phase: "confirmation")
        try act("Confirm Celestial Body")
        XCTAssertEqual(model.state.confirmed, ["ARAM_CelestialBody"])
        XCTAssertTrue(model.state.inferred.isEmpty)
        // An actual gap in the sampled timeline must still cancel a press.
        try frame(picker("Heavy Hitter"), after: 0.05, "stall")
        try frame(picker("Heavy Hitter"), after: 0.22, "stall")
        XCTAssertTrue(model.sampleStage(at: time + 0.025), "stall idle")
        button = 1
        XCTAssertTrue(model.sampleStage(at: time + 0.050), "stall down")
        XCTAssertFalse(model.sampleStage(at: time + 0.160), "110 ms gap")
        XCTAssertFalse(model.fixtureReleased)
        XCTAssertEqual(candidates.count, 3)
        model.setClickInference(false)
        XCTAssertEqual(model.state.confirmed, ["ARAM_CelestialBody"])
        model.apply(tracker.apiResult(LiveFetch(state: .noGame, outcome: .timeout), now: time + 11))
        XCTAssertTrue(model.state.confirmed.isEmpty, "match reset")
        XCTAssertTrue(model.state.inferred.isEmpty, "match reset")
    }
}

extension ClickInferenceTests {
    @MainActor
    func testOnlyTheUncoveredFrontWindowAndOurClickThroughPanelPass() {
        func window(_ id: Int, _ frame: CGRect) -> [String: Any] {
            let flipped = CGRect(x: frame.minX, y: 1080 - frame.maxY, width: frame.width, height: frame.height)
            return [kCGWindowNumber as String: id, kCGWindowBounds as String: flipped.dictionaryRepresentation,
                    kCGWindowOwnerPID as String: 101, kCGWindowLayer as String: 0]
        }
        let game = window(7, place.frame)
        let panel = window(8, place.frame)
        let popup = window(9, place.frame.insetBy(dx: 300, dy: 150))
        func clear(_ windows: [[String: Any]], pid: Int = 101, overlay: Int? = 8) -> Bool {
            LiveGameSource.uncovered(place, pid: pid, primaryHeight: 1080, overlayID: overlay, windows: windows)
        }
        XCTAssertTrue(clear([panel, game, popup]))
        XCTAssertFalse(clear([popup, game]))
        XCTAssertFalse(clear([panel, game], overlay: nil))
        XCTAssertFalse(clear([game], pid: 102))
        XCTAssertFalse(clear([window(7, place.frame.offsetBy(dx: 1, dy: 0))]))
        XCTAssertFalse(clear([window(7, place.frame.insetBy(dx: 10, dy: 10))]))
        XCTAssertFalse(clear([panel]))
        let windows = Array(repeating: window(99, CGRect(x: 0, y: 0, width: 80, height: 25)), count: 30) + [panel, game]
        let start = ProcessUsage.cpuSeconds()
        var passed = 0
        for _ in 0..<1000 where clear(windows) { passed += 1 }
        XCTAssertEqual(passed, 1000)
        print("Synthetic window gating, CPU ms for 1000 checks", (ProcessUsage.cpuSeconds() - start) * 1000)
    }
}

extension ClickInferenceTests {
    private func stampedRow() throws -> ClickInference.Row {
        let base = try XCTUnwrap(makeRow())
        let slots = base.centres.enumerated().map { i, x in
            SlotReading.matched(ReadCard(augmentID: names[i], box: CGRect(x: x - 0.05, y: 0.38, width: 0.1, height: 0.03), slot: i))
        }
        var reading = PickerReading(slots: slots, exactTriple: true, headingVisible: true)
        reading.prints = SlotPrint.prints(of: MockPicker.render(names: Array(names.prefix(3)), size: place.frame.size))
        return try XCTUnwrap(ClickInference.Row(reading, place: place))
    }

    func testSame150FastPressPhasesWithTimedTitleWitness() throws {
        let row = try stampedRow()
        let point = CGPoint(x: place.frame.midX, y: place.frame.midY)
        // Same 25 onset phases and six durations as testSamplingPhaseAndWitnessMisses.
        // First packaged pilot: 240 samples in 3 s. Replay all 20 measured
        // non-cancelled presentation offsets in acquisition order, then wrap.
        let offsets = [45, 34, 21, 16, 42, 24, 42, 12, 14, 14, 14, 15, 12, 38, 24, 19, 44, 30, 20, 29]
        let period = 12_500 // microseconds including scheduler overhead
        for (duration, expected) in [(15, 0), (35, 13), (50, 18), (75, 25), (100, 25), (150, 25)] {
            var successes = 0
            for phase in 0..<25 {
                var d = armed(row)
                _ = d.sample(buttons: 0, point: nil, at: 1.5)
                let down = (phase + 1) * 1000
                let up = down + duration * 1000
                var presented: Int?
                for tick in stride(from: period, through: 200_000, by: period) {
                    let pressed = tick >= down && tick < up
                    if d.sample(buttons: pressed ? 1 : 0, point: point, at: 1.5 + Double(tick) / 1e6) {
                        presented = tick + offsets[phase % offsets.count] * 1000
                    }
                    if tick >= up { break }
                }
                if let presented, presented < up {
                    d.witness(.init(presented: 1.5 + Double(presented) / 1e6, prints: row.prints), place: place)
                }
                if finish(&d) == row.ids[1] { successes += 1 }
            }
            print("fast replay durationMs=\(duration) observed=\(successes)/25")
            XCTAssertEqual(successes, expected)
        }
    }

    func testFreshWitnessRequiredAndRerollInvalidatesEverySlot() throws {
        let row = try stampedRow()
        let point = CGPoint(x: place.frame.midX, y: place.frame.midY)
        let replacement = MockPicker.render(names: ["Goliath", "Heavy Hitter", "Recursion"], size: place.frame.size)
        for control in ["missing", "old", "late", "releaseGap", "wrongWindow", "partial", "rerollBefore",
                        "rerollAfter", "drag", "occlusion", "downClosure", "lateGameplay", "blank"] {
            var d = armed(row)
            _ = d.sample(buttons: 0, point: nil, at: 1.5)
            XCTAssertTrue(d.sample(buttons: 1, point: point, at: 1.51))
            let held = control == "drag" ? CGPoint(x: point.x + 16, y: point.y) : point
            _ = d.sample(buttons: 1, point: held, at: 1.52)
            _ = d.sample(buttons: 1, point: point, at: 1.53)
            _ = d.sample(buttons: 0, point: point, at: 1.54)
            var seen = row.prints
            var target = place
            var pts = 1.525
            switch control {
            case "old": pts = 1.509
            case "late": pts = 1.55
            case "releaseGap": pts = 1.535
            case "wrongWindow": target.windowID += 1
            case "partial": seen[2] = nil
            case "rerollBefore": seen = SlotPrint.prints(of: replacement)
            case "downClosure", "lateGameplay": seen = SlotPrint.prints(of: MockPicker.render(.afterPick, size: place.frame.size))
            case "blank": seen[0] = SlotPrint(cells: Array(repeating: 0, count: 576))
            default: break
            }
            if control != "missing" { d.witness(.init(presented: pts, prints: seen), place: target) }
            if control == "rerollAfter" { d.see(try XCTUnwrap(makeRow(replacement: "Other")), started: 1.61, now: 1.7) }
            if control == "occlusion" {
                XCTAssertNil(d.exit(place: place, started: 1.7, now: 1.8, closed: false))
                d.see(row, started: 1.85, now: 1.94)
            }
            XCTAssertNil(finish(&d), control)
        }
    }
}
