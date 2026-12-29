import AppKit
import Darwin
import MayhemCore

/// What `--rehearse` writes with `--report`. Nothing in it comes from a real game or a real screen.
struct RehearsalReport: Codable, Equatable {
    struct Check: Codable, Equatable {
        var section: String
        var line: Int
        var step: String
        var passed: Bool
        var problems: [String]
        var phase: String
        var overlayVisible: Bool
        var shown: [String?]
        var onStage: [String?]
        var frameMatchesStage: Bool
        var appActive: Bool
        var overlayIsKey: Bool
        var frontmostIsMayhem: Bool
        var clicksPassThrough: Bool
        var hitTest: String
        var latencyMs: Int?
        var cpuPercent: Double
        var memoryMB: Double
        var waitMs: Int?
        var captureMs: Int?
        var readMs: Int?
    }

    struct Latency: Codable, Equatable {
        var kind: String
        var count: Int
        var medianMs: Int
        var worstMs: Int
        var p95Ms: Int = 0
    }

    var schema = 1
    var seed: UInt64
    var champions: [String]
    var capture: String
    var realCaptureExercised: Bool
    var screenRecordingGranted: Bool
    var endpoint: String
    var skippedSizes: [String]
    var checks: [Check]
    var latencies: [Latency]
    var readMs: Latency
    var probeIntervalMs: Latency
    var captures: Int
    var readingsApplied: Int
    var staleReadingsDiscarded: Int
    var lobbyReadings: Int
    var lobbyReadingsDiscarded: Int
    var partialReads: Int
    var missedCards: Int
    var falsePositives: Int
    var wrongOrStaleNotes: Int
    /// Times Mayhem itself became active, frontmost or key. Must be 0.
    var ownFocusChanges: Int
    /// Other apps coming forward on this Mac during the run. Noise, not our doing.
    var foreignFrontmostChanges: Int
    var cpuPercentAverage: Double
    var cpuPercentWorst: Double
    var memoryMBWorst: Double
    var seconds: Double
    var failures: [String]
    /// Sections with a failed check or a wrong overlay seen between checks.
    var failedSections: [String]
    var diagnostics: String

    var passed: Bool { failures.isEmpty }

    static func latency(_ kind: String, _ values: [Int]) -> Latency {
        let sorted = values.sorted()
        return Latency(kind: kind, count: sorted.count, medianMs: sorted.isEmpty ? 0 : sorted[sorted.count / 2], worstMs: sorted.last ?? 0,
                       p95Ms: sorted.isEmpty ? 0 : sorted[sorted.count - 1 - sorted.count / 20])
    }

    /// The short table printed at the end of a run.
    var summary: String {
        func pad(_ text: String, _ width: Int) -> String {
            text.count >= width ? text : text + String(repeating: " ", count: width - text.count)
        }
        let passedChecks: Int = checks.filter(\.passed).count
        let verdict: String = passed ? "PASSED" : "FAILED"
        let duration: Int = Int(seconds)
        var lines = ["Mayhem rehearsal: \(verdict). \(passedChecks) of \(checks.count) checks passed, \(failures.count) failures, in \(duration) s"]
        lines.append("frames: \(capture)")
        lines.append("champions: \(champions.joined(separator: ", "))   seed: \(seed)")
        if !skippedSizes.isEmpty {
            lines.append("sizes skipped (screen too small): \(skippedSizes.joined(separator: ", "))")
        }
        lines.append("")
        lines.append(pad("section", 52) + pad("checks", 8) + "result")
        var order: [String] = []
        for check in checks where !order.contains(check.section) {
            order.append(check.section)
        }
        for section in order {
            let group = checks.filter { $0.section == section }
            let failed: Bool = failedSections.contains(section) || !group.allSatisfy(\.passed)
            let result: String = failed ? "FAIL" : "pass"
            lines.append(pad(section, 52) + pad(String(group.count), 8) + result)
        }
        lines.append("")
        lines.append(pad("measure", 48) + pad("count", 8) + pad("median", 10) + pad("p95", 10) + "worst")
        for row in latencies + [readMs, probeIntervalMs] {
            let median: String = "\(row.medianMs) ms"
            let worst: String = "\(row.worstMs) ms"
            lines.append(pad(row.kind, 48) + pad(String(row.count), 8) + pad(median, 10) + pad("\(row.p95Ms) ms", 10) + worst)
        }
        lines.append("")
        lines.append("captures \(captures), readings applied \(readingsApplied), stale readings discarded \(staleReadingsDiscarded)")
        lines.append("champion select readings \(lobbyReadings), discarded because the lobby had ended \(lobbyReadingsDiscarded)")
        lines.append("partial reads \(partialReads), missed cards \(missedCards), false positives \(falsePositives), wrong or stale notes \(wrongOrStaleNotes)")
        lines.append(String(format: "cpu average %.1f%%, worst %.1f%%; memory worst %.0f MB", cpuPercentAverage, cpuPercentWorst, memoryMBWorst))
        lines.append("Mayhem took focus \(ownFocusChanges) times; other apps came forward \(foreignFrontmostChanges) times (noise on a shared Mac)")
        if !failures.isEmpty {
            lines.append("")
            lines.append("failures:")
            lines += failures.map { "  " + $0 }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// CPU time and memory of this process, for the rehearsal's own measurements.
enum ProcessUsage {
    static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    static func memoryMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }
}

/// Small repeatable generator so a run can be replayed with `--seed`.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

enum RehearsalCast {
    /// Champions and augment names for one run: `c1`..., `a1`... Champions with notes and augments with notes come first.
    static func variables(store: ContentStore, seed: UInt64) -> [String: String] {
        var generator = SeededGenerator(seed: seed)
        func pick(_ preferred: [String], _ others: [String], _ count: Int) -> [String] {
            Array((preferred.shuffled(using: &generator) + others.shuffled(using: &generator)).prefix(count))
        }
        let champions = pick(
            store.champions.filter(\.hasProfile).map(\.name), store.champions.filter { !$0.hasProfile }.map(\.name),
            RehearsalScript.champions
        )
        let usable = store.augments.filter { !$0.variantOnly }
        let augments = pick(
            usable.filter { $0.effect != nil }.map(\.name), usable.filter { $0.effect == nil }.map(\.name),
            RehearsalScript.augments
        )
        var variables: [String: String] = [:]
        for (index, name) in champions.enumerated() {
            variables["c\(index + 1)"] = name.replacingOccurrences(of: " ", with: "_")
        }
        // Short one-word names fit the mock lobby's narrow bench columns.
        let short: [String] = store.champions.map(\.name).filter { name in
            name.count <= 8 && name.allSatisfy(\.isLetter) && !champions.contains(name)
        }
        for (index, name) in short.shuffled(using: &generator).prefix(RehearsalScript.lobbyChampions).enumerated() {
            variables["l\(index + 1)"] = name
        }
        for (index, name) in augments.enumerated() {
            variables["a\(index + 1)"] = name
        }
        return variables
    }
}

/// Runs a scenario against the real app loop: the fake Live Client server answers the production
/// client, the stage stands in for the game window, and every step is checked and timed.
@MainActor
final class Rehearsal {
    private let model: AppModel
    private let overlay: OverlayController
    private let stage: Stage
    private let lobbyStage: LobbyStage
    private let lobby: LobbyWatcher
    private let lobbyPanel: LobbyPanelController
    private let server: FakeLiveServer
    private let scenario: Scenario
    private let seed: UInt64
    private let champions: [String]
    private let realCapture: Bool

    private var section = ""
    private var game: FakeGame?
    private var checks: [RehearsalReport.Check] = []
    private var failures: [String] = []
    private var skippedSizes: [String] = []

    // What the stage shows, as the overlay should show it: one augment id per slot, or nil for "nothing".
    private var truth: [String?]?
    private var previousTruth: [String?]?
    private var truthChangedAt: TimeInterval = 0
    private var freshReadings = 0
    private var lateReadingPending = false
    private var holdNext: TimeInterval = 0
    private var heldGeneration: Int?

    private var changeAt: TimeInterval?
    private var capturedAt: TimeInterval?
    private var lastOverlayChange: (at: TimeInterval, kind: String, start: TimeInterval?, captured: TimeInterval?, read: Int?)?
    private var shownBefore: (slots: [String?], frame: CGRect)?
    private var latencies: [String: [Int]] = [:]
    private var missedCards = 0
    private var partialReads = 0
    private var falsePositives = 0
    private var wrongNotes = 0
    private var foreignFrontmostChanges = 0
    private var ownFocusChanges = 0
    private var hadFocus = false
    private var failedSections: [String] = []
    private var lastFrontmost: pid_t?
    private var cpuSamples: [Double] = []
    private var memoryWorst = 0.0
    private var lastCPU = (at: 0.0, seconds: 0.0)
    private var lobbyChangeAt: TimeInterval?
    /// True while the newest scripted change was the Live Client going quiet, not the screen changing.
    private var lastChangeWasAPI = false
    private var lobbyShownAt: TimeInterval?
    private var lobbyWasShown = false

    init(model: AppModel, overlay: OverlayController, stage: Stage, lobbyStage: LobbyStage, lobby: LobbyWatcher,
         lobbyPanel: LobbyPanelController, server: FakeLiveServer, scenario: Scenario,
         seed: UInt64, champions: [String], realCapture: Bool) {
        self.model = model
        self.overlay = overlay
        self.stage = stage
        self.lobbyStage = lobbyStage
        self.lobby = lobby
        self.lobbyPanel = lobbyPanel
        self.server = server
        self.scenario = scenario
        self.seed = seed
        self.champions = champions
        self.realCapture = realCapture
    }

    /// A real capture can still return the window's previous picture for a moment after it redraws.
    static let realCaptureLag: TimeInterval = 0.7

    private var now: TimeInterval { model.now }

    func run() async -> RehearsalReport {
        let started = now
        lastCPU = (now, ProcessUsage.cpuSeconds())
        lastFrontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
        overlay.onChange = { [weak self] content in self?.overlayChanged(content) }
        lobbyPanel.onChange = { [weak self] shown in self?.lobbyChanged(shown != nil) }
        model.probe.holdReading = { [weak self] generation in self?.hold(generation) ?? 0 }
        model.probe.onCaptured = { [weak self] generation in self?.captured(generation) }
        model.probe.onApplied = { [weak self] startedAt in self?.readingApplied(captureStartedAt: startedAt) }

        var skipping = false
        for line in scenario.lines {
            if case .size = line.step {
                skipping = false
            } else if skipping {
                continue
            }
            switch line.step {
            case .checkFit:
                await checkFit(line)
            case .section(let name):
                section = name
            case .size(let size, let optional):
                if stage.resize(to: size) {
                    changeAt = now
                } else if optional {
                    skipping = true
                    skippedSizes.append("\(Int(size.width))x\(Int(size.height))")
                } else {
                    fail(line, "the screen is too small for \(Int(size.width))x\(Int(size.height))")
                    skipping = true
                }
            case .move(let offset):
                stage.move(by: offset)
                changeAt = now
            case .api(let api):
                answer(api, line)
                changeAt = now
                switch api {
                case .game, .level, .resume: lastChangeWasAPI = false
                case .refuse, .timeout, .malformed, .http: lastChangeWasAPI = true
                }
            case .scene(let scene):
                lastChangeWasAPI = false
                await show(scene, line)
            case .delayReading(let seconds):
                holdNext = seconds
                heldGeneration = nil
            case .permission(let missing):
                lastChangeWasAPI = false
                model.permissionOverride = missing ? .missing : nil
                changeAt = now
            case .front(let front):
                lastChangeWasAPI = false
                stage.front = front
                // Stands in for the workspace telling the app that another app came forward.
                model.surroundingsChanged()
                changeAt = now
            case .wait(let seconds):
                try? await Task.sleep(for: .seconds(seconds))
            case .expect(let expectation):
                await check(expectation, line)
            case .lobby(let step):
                showLobby(step)
            case .expectLobby(let expectation):
                await checkLobby(expectation, line)
            }
        }

        overlay.onChange = nil
        lobbyPanel.onChange = nil
        model.probe.holdReading = nil
        model.probe.onCaptured = nil
        model.probe.onApplied = nil

        let starts = model.probe.captureStarts
        var intervals: [Int] = []
        for (later, earlier) in zip(starts.dropFirst(), starts) {
            let gap: Int = Int((later - earlier) * 1000)
            intervals.append(gap)
        }
        let cpuTotal: Double = cpuSamples.reduce(0, +)
        let cpuAverage: Double = cpuSamples.isEmpty ? 0 : cpuTotal / Double(cpuSamples.count)
        let captureText: String = realCapture
            ? "real ScreenCaptureKit capture of the stage window"
            : "drawn in memory and injected; real capture NOT exercised (Screen Recording not granted to this build)"
        var latencyRows: [RehearsalReport.Latency] = []
        for kind in latencies.keys.sorted() {
            latencyRows.append(RehearsalReport.latency(kind, latencies[kind] ?? []))
        }
        return RehearsalReport(
            seed: seed,
            champions: champions,
            capture: captureText,
            realCaptureExercised: realCapture,
            screenRecordingGranted: ScreenCapture.permission == .granted,
            endpoint: "http://127.0.0.1:\(server.port)",
            skippedSizes: skippedSizes,
            checks: checks,
            latencies: latencyRows,
            readMs: RehearsalReport.latency("card reading (OCR)", model.probe.readTimes),
            probeIntervalMs: RehearsalReport.latency("interval between capture starts", intervals),
            captures: model.probe.captures,
            readingsApplied: model.probe.applied,
            staleReadingsDiscarded: model.probe.discarded,
            lobbyReadings: lobby.readings,
            lobbyReadingsDiscarded: lobby.discarded,
            partialReads: partialReads,
            missedCards: missedCards,
            falsePositives: falsePositives,
            wrongOrStaleNotes: wrongNotes,
            ownFocusChanges: ownFocusChanges,
            foreignFrontmostChanges: foreignFrontmostChanges,
            cpuPercentAverage: cpuAverage,
            cpuPercentWorst: cpuSamples.max() ?? 0,
            memoryMBWorst: memoryWorst,
            seconds: now - started,
            failures: failures,
            failedSections: failedSections,
            diagnostics: model.log.report()
        )
    }

    // MARK: Steps

    private func markSectionFailed() {
        if !failedSections.contains(section) {
            failedSections.append(section)
        }
    }

    private func fail(_ line: Scenario.Line, _ message: String) {
        failures.append("line \(line.number) (\(section)): \(message)")
        markSectionFailed()
    }

    /// Keep the drawn offer fixed. Exercise a purchase through the loopback Live Client,
    /// then the same confirmation and correction action the status menu uses.
    private func checkFit(_ line: Scenario.Line) async {
        func values() -> [Int] { overlay.content?.slots.compactMap { $0?.score?.value } ?? [] }
        let initial = values()
        guard initial.count == 3, model.state.confirmed.isEmpty else { return fail(line, "missing or stale Fit") }
        game?.hasDeathcap = true
        answer(.resume, line)
        let deadline = now + 5
        while now < deadline && values() == initial { try? await Task.sleep(for: .milliseconds(20)) }
        let bought = [initial[0] + 2, initial[1], initial[2]]
        guard values() == bought else { return fail(line, "inventory did not update Fit") }
        let session = model.pickSession
        model.togglePick("ARAM_CelestialBody", session: session)
        if values() != [bought[0], bought[1] + 2, bought[2]] { fail(line, "confirmed pick did not update Fit") }
        model.togglePick("ARAM_CelestialBody", session: session)
        if values() != bought { fail(line, "correction did not restore Fit") }

        await show(.combat, line)
        let closed = now + 4
        while now < closed && model.state.offer != nil { try? await Task.sleep(for: .milliseconds(20)) }
        guard model.state.offer == nil, model.state.confirmed.isEmpty else { return fail(line, "picker closure recorded a pick") }
        game?.bladeWaltz = true
        answer(.resume, line)
        let observed = now + 6
        while now < observed && model.state.confirmed.isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
        guard model.state.confirmed == [PickDetection.id] else { return fail(line, "missing local spell transition") }
        await show(.picker(["Eureka", "Heavy Hitter", "Recursion"]), line)
        let reopened = now + 4
        while now < reopened && values().count != 3 { try? await Task.sleep(for: .milliseconds(20)) }
        guard model.state.scores["ARAM_HeavyHitter"]?.context == 2 else { return fail(line, "detected pick did not affect Fit") }
        model.togglePick(PickDetection.id, session: session)
        if model.state.scores["ARAM_HeavyHitter"]?.context != 0 { fail(line, "automatic pick correction failed") }
        await checkInferredPick(line)
    }

    /// Feed values only to the fake stage. No OS input or user button state.
    private func checkInferredPick(_ line: Scenario.Line) async {
        var samples = 0
        let selected = "ARAM_Goliath"
        await show(.picker(["Eureka", "Goliath", "Recursion"]), line)
        model.fixtureButton = { target in
            samples += 1
            return ((3...8).contains(samples) ? 1 : 0, CGPoint(x: target.frame.midX, y: target.frame.midY))
        }
        model.setClickInference(true)
        defer {
            model.setClickInference(false)
            model.fixtureButton = nil
        }
        let ready = now + 4
        while now < ready && !model.fixtureReleased { try? await Task.sleep(for: .milliseconds(10)) }
        guard model.fixtureReleased, model.state.offer?.augmentIDs.contains(selected) == true,
              model.state.inferred.isEmpty else { return fail(line, "missing or premature click inference") }
        await show(.combat, line)
        let closed = now + 3
        while now < closed && model.state.offer != nil { try? await Task.sleep(for: .milliseconds(20)) }
        guard model.state.inferred == [selected], model.state.confirmed.isEmpty else {
            return fail(line, "unverified click transition")
        }
        await show(.picker(["Eureka", "Heavy Hitter", "Recursion"]), line)
        let reopened = now + 4
        while now < reopened && model.state.offer == nil { try? await Task.sleep(for: .milliseconds(20)) }
        guard model.state.scores["ARAM_HeavyHitter"]?.context == 2 else { return fail(line, "missing inferred Fit") }
        model.rejectInference(selected, session: model.pickSession)
        guard model.state.scores["ARAM_HeavyHitter"]?.context == 0, model.state.inferred.isEmpty else {
            return fail(line, "inferred correction did not restore Fit")
        }
    }

    private func answer(_ api: ScenarioStep.API, _ line: Scenario.Line) {
        let next: FakeAnswer
        switch api {
        case .refuse: next = .refuse
        case .timeout: next = .timeout
        case .malformed: next = .malformed
        case .http(let status): next = .http(status)
        case .game(let champion, let level, let mode):
            game = FakeGame(champion: champion, level: level, mode: mode, baseTime: 0, startedAt: now)
            next = .game(game!)
        case .level(let level):
            game?.level = level
            guard let game else { return fail(line, "no game is running") }
            next = .game(game)
        case .resume:
            guard let game else { return fail(line, "no game is running") }
            next = .game(game)
        }
        do {
            try server.set(next)
        } catch {
            fail(line, "the fake Live Client server could not switch: \(error)")
        }
    }

    private func id(_ name: String, _ line: Scenario.Line) -> String? {
        let augment = model.store.augments.first { $0.name == name }
        if augment == nil {
            fail(line, "no augment is called \"\(name)\"")
        }
        return augment?.id
    }

    private func show(_ scene: ScenarioStep.Scene, _ line: Scenario.Line) async {
        if holdNext > 0 {
            // Wait until the reading that will be held back has taken its picture of the old cards.
            let deadline = now + 4
            while heldGeneration == nil, now < deadline {
                try? await Task.sleep(for: .milliseconds(10))
            }
            if heldGeneration == nil {
                fail(line, "no capture happened to hold back")
            }
            lateReadingPending = true
        }

        let mock: MockPicker.Scene
        let next: [String?]?
        switch scene {
        case .picker(let names):
            mock = .picker(names: names)
            next = names.map { id($0, line) }
        case .unreadable(let index, let names):
            mock = .pickerUnreadable(names: names, unreadable: index)
            next = names.enumerated().map { $0.offset == index ? nil : id($0.element, line) }
        case .shop:
            mock = .shop(items: Array(model.store.items.prefix(30)))
            next = nil
        case .combat:
            mock = model.fixtureButton == nil ? .combat : .afterPick
            next = nil
        case .scoreboard(let sentence, let stacked):
            mock = .scoreboard(sentenceAugment: sentence, stacked: stacked)
            next = nil
        }
        stage.show(mock)
        previousTruth = truth
        truth = next
        truthChangedAt = now
        freshReadings = 0
        changeAt = now
    }

    // MARK: Champion select

    private func showLobby(_ step: ScenarioStep.Lobby) {
        lobbyChangeAt = now
        switch step {
        case let .show(team, bench):
            lobbyStage.window.orderFrontRegardless()
            lobbyStage.show(.lobby(team: team, bench: bench))
        case let .page(names):
            lobbyStage.show(.clientPage(names: names))
        case let .front(front):
            lobbyStage.front = front
            // Stands in for the workspace telling the app that another app came forward.
            lobby.frontChanged()
        case .close:
            lobbyStage.window.orderOut(nil)
        }
    }

    private func lobbyChanged(_ shown: Bool) {
        if shown != lobbyWasShown {
            lobbyShownAt = now
            lobbyWasShown = shown
        }
    }

    private func lobbyProblems(_ expectation: ScenarioStep.LobbyExpectation) -> [String] {
        var problems: [String] = []
        let shown = lobbyPanel.shown
        if expectation.shown != (shown != nil) {
            problems.append(expectation.shown ? "the champion select panel is not shown" : "the champion select panel is shown")
        }
        if expectation.shown != lobbyPanel.panel.isVisible {
            problems.append("the champion select panel window is \(lobbyPanel.panel.isVisible ? "visible" : "not visible")")
        }
        if let shown, let names = expectation.names {
            let listed: Set<String> = Set(shown.content.rows.map(\.name))
            if listed != Set(names) {
                let missing: Int = Set(names).subtracting(listed).count
                let extra: Int = listed.subtracting(Set(names)).count
                problems.append("the panel lists \(listed.count) champions: \(missing) missing, \(extra) not in the lobby")
            }
        }
        if shown != nil {
            if !lobbyPanel.panel.ignoresMouseEvents { problems.append("the champion list takes mouse events") }
            if !lobbyPanel.panel.frame.contains(lobbyPanel.linkPanel.frame) { problems.append("the link region is outside the list") }
            if lobbyPanel.linkPanel.frame.height > 20 { problems.append("the link region is larger than its words") }
            if model.state.phase != .noGame { problems.append("the champion select panel shows during a game") }
        }
        if NSApp.isActive { problems.append("Mayhem became the active app") }
        if lobbyPanel.panel.isKeyWindow || lobbyPanel.linkPanel.isKeyWindow { problems.append("a champion select panel became the key window") }
        return problems
    }

    private func checkLobby(_ expectation: ScenarioStep.LobbyExpectation, _ line: Scenario.Line) async {
        let began = now
        var found = lobbyProblems(expectation)
        while !found.isEmpty, now - began < expectation.within {
            try? await Task.sleep(for: .milliseconds(15))
            found = lobbyProblems(expectation)
        }
        var latency: Int?
        if found.isEmpty, let changed = lobbyChangeAt, let at = lobbyShownAt, at >= changed {
            let kind: String = expectation.shown ? "champion select panel appears" : "champion select panel hides"
            latency = Int((at - changed) * 1000)
            latencies[kind, default: []].append(latency ?? 0)
        }
        lobbyChangeAt = nil
        let holdUntil = now + expectation.hold
        while found.isEmpty, now < holdUntil {
            try? await Task.sleep(for: .milliseconds(50))
            found = lobbyProblems(expectation).map { "\($0) (during the \(Int(expectation.hold)) s hold)" }
        }
        let memory = ProcessUsage.memoryMB()
        memoryWorst = max(memoryWorst, memory)
        checks.append(RehearsalReport.Check(
            section: section, line: line.number, step: line.text, passed: found.isEmpty, problems: found,
            phase: model.state.phase.rawValue, overlayVisible: overlay.content != nil,
            shown: [], onStage: [], frameMatchesStage: true,
            appActive: NSApp.isActive, overlayIsKey: lobbyPanel.panel.isKeyWindow, frontmostIsMayhem: false,
            clicksPassThrough: lobbyPanel.panel.ignoresMouseEvents, hitTest: "not checked",
            latencyMs: latency, cpuPercent: 0, memoryMB: memory
        ))
        for problem in found {
            fail(line, problem)
        }
    }

    // MARK: Watching the overlay

    private func hold(_ generation: Int) -> TimeInterval {
        generation == heldGeneration ? holdNext : 0
    }

    private func captured(_ generation: Int) {
        capturedAt = now
        if holdNext > 0, heldGeneration == nil {
            heldGeneration = generation
        }
    }

    private nonisolated static func agrees(_ shown: [String?], with stage: [String?]?) -> Bool {
        guard let stage, shown.count == stage.count else { return false }
        return zip(shown, stage).allSatisfy { $0 == nil || $0 == $1 }
    }

    /// Readings whose picture was taken after the stage changed, that the overlay may still lag behind.
    /// Core keeps each column on its own: a changed card is committed after `StableCards.confirmations`
    /// matching readings. A card whose title vanished gets no extra allowance: its pixels changed,
    /// so its note must go with the first reading.
    private var staleAllowance: Int {
        truth == nil ? SessionTracker.negativesToHide : StableCards.confirmations
    }

    /// Every shown column is the card on the stage, or still the card from before while the allowance lasts.
    nonisolated static func agrees(_ shown: [String?], with stage: [String?]?, before: [String?]?, beforeAllowed: Bool) -> Bool {
        guard let stage, shown.count == stage.count else {
            return beforeAllowed && agrees(shown, with: before)
        }
        for index in shown.indices {
            guard let card = shown[index] else { continue }
            if card == stage[index] { continue }
            let old: String? = before.flatMap { $0.indices.contains(index) ? $0[index] : nil }
            if beforeAllowed, old == card { continue }
            return false
        }
        return true
    }

    private func judge(_ shown: [String?], after event: String) {
        let age = now - truthChangedAt
        let limit = lateReadingPending ? SessionTracker.captureWatchdog + 4 : 4
        let beforeAllowed = freshReadings < staleAllowance && age < limit
        if Self.agrees(shown, with: truth, before: previousTruth, beforeAllowed: beforeAllowed) { return }
        wrongNotes += 1
        if truth == nil {
            falsePositives += 1
        }
        let shownText = shown.map { $0 ?? "-" }.joined(separator: ", ")
        let stageText = truth.map { $0.map { $0 ?? "-" }.joined(separator: ", ") } ?? "nothing"
        let ageMs: Int = Int(age * 1000)
        let message: String = "after \(event) the overlay showed [\(shownText)] while the stage showed [\(stageText)]"
        failures.append("\(section): \(message) (\(ageMs) ms after the stage changed, \(freshReadings) fresh readings applied)")
        markSectionFailed()
    }

    private func overlayChanged(_ content: OverlayContent?) {
        let slots = content?.slots.map { $0?.augmentID }
        let kind: String
        switch (shownBefore, content) {
        case (nil, nil): return
        case (nil, _?): kind = "offer appears"
        case (_?, nil):
            // What a player feels is the first one. The second is the 10 s grace for a silent API, by design.
            let apiLost: Bool = lastChangeWasAPI
            kind = apiLost ? "notes hide after the API is lost (10 s grace)" : "notes hide after the cards vanish"
        case let (before?, now?):
            kind = before.slots != slots! ? (lateReadingPending ? "cards change (late reading held back)" : "cards change") : (before.frame != now.frame ? "window move or resize followed" : "same")
        }
        shownBefore = content.map { (slots!, $0.frame) }
        lastOverlayChange = (now, kind, model.probe.captureStarts.last, capturedAt, model.probe.readTimes.last)
        if let slots {
            judge(slots, after: "an overlay update")
            if Self.agrees(slots, with: truth), slots != truth! {
                partialReads += 1
            }
        }
    }

    private func readingApplied(captureStartedAt: TimeInterval) {
        guard captureStartedAt > truthChangedAt + (realCapture ? Self.realCaptureLag : 0) else {
            if lateReadingPending, holdNext > 0 {
                // The held-back reading of the old cards has now arrived, after a newer one.
                lateReadingPending = false
                holdNext = 0
                heldGeneration = nil
            }
            return
        }
        freshReadings += 1
        if freshReadings >= staleAllowance, let content = overlay.content {
            judge(content.slots.map { $0?.augmentID }, after: "a fresh reading")
        }
    }

    // MARK: Checks

    /// `holding`: the offer was already shown in full; a column that reads as covered for one reading
    /// is counted as a partial read, not as a wrong overlay.
    private func problems(_ expectation: ScenarioStep.Expectation, holding: Bool = false) -> [String] {
        var problems: [String] = []
        let content = overlay.content
        if let phase = expectation.phase, model.state.phase != phase {
            problems.append("phase is \(model.state.phase.rawValue), expected \(phase.rawValue)")
        }
        if expectation.overlayShown != (content != nil) {
            problems.append(expectation.overlayShown ? "overlay is hidden, expected shown" : "overlay is shown, expected hidden")
        }
        if overlay.panel.isVisible != (content != nil) {
            problems.append("overlay window visibility does not match its content")
        }
        if expectation.overlayShown, let content {
            if content.slots.compactMap({ $0 }).contains(where: { $0.score == nil }) {
                problems.append("a read card has no final Fit")
            }
            let shown = content.slots.map { $0?.augmentID }
            let expected: [String?] = truth ?? []
            let nothingShown: Bool = shown.allSatisfy { $0 == nil }
            let wrong: Bool = holding ? (!Self.agrees(shown, with: truth) || nothingShown) : shown != expected
            if wrong {
                problems.append("overlay slots do not match the stage")
            }
            if overlay.panel.frame != stage.window.frame {
                problems.append("overlay frame \(overlay.panel.frame) is not the stage frame \(stage.window.frame)")
            }
            if let champion = expectation.champion, content.champion?.name != champion {
                problems.append("overlay champion is \(content.champion?.name ?? "none"), expected \(champion)")
            }
            if !content.simulation {
                problems.append("overlay is not marked SIMULATION")
            }
        }
        return problems
    }

    private func check(_ expectation: ScenarioStep.Expectation, _ line: Scenario.Line) async {
        let began = now
        var found = problems(expectation)
        while !found.isEmpty, now - began < expectation.within {
            try? await Task.sleep(for: .milliseconds(15))
            found = problems(expectation)
        }
        var latency: Int?
        var waitMs: Int?, captureMs: Int?, readMs: Int?
        if found.isEmpty, let changeAt, let change = lastOverlayChange, change.at >= changeAt, change.kind != "same" {
            latency = Int((change.at - changeAt) * 1000)
            latencies[change.kind, default: []].append(latency!)
            if change.kind == "offer appears" || change.kind.hasPrefix("cards change"),
               let start = change.start, let end = change.captured, start >= changeAt, end >= start {
                waitMs = Int((start - changeAt) * 1000)
                captureMs = Int((end - start) * 1000)
                readMs = change.read
            }
        }
        changeAt = nil

        let holdUntil = now + expectation.hold
        while found.isEmpty, now < holdUntil {
            try? await Task.sleep(for: .milliseconds(50))
            found = problems(expectation, holding: true).map { "\($0) (during the \(Int(expectation.hold)) s hold)" }
        }

        // The app must stay out of the way: never active, never key, clicks go to the game.
        let content = overlay.content
        let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let frontmostIsMayhem = frontmost == ProcessInfo.processInfo.processIdentifier
        let overlayIsKey = NSApp.keyWindow === overlay.panel || overlay.panel.isKeyWindow
        if frontmost != lastFrontmost {
            // Another app coming forward on a shared Mac is not our doing.
            if !frontmostIsMayhem { foreignFrontmostChanges += 1 }
            lastFrontmost = frontmost
        }
        let hasFocus: Bool = frontmostIsMayhem || overlayIsKey || NSApp.isActive
        if hasFocus, !hadFocus { ownFocusChanges += 1 }
        hadFocus = hasFocus
        var hit = "not checked"
        if let content, let slot = content.slots.firstIndex(where: { $0 != nil }) {
            let sized = OverlayMetrics.fitted(to: content.frame.size)
            let metrics = content.centres.map { sized.columns(at: $0) } ?? sized.columns(content.slots.count)
            let badge = BadgeLayout.make(window: content.frame.size, height: metrics.scoreSize, metrics: metrics).frames[slot]
            let point = CGPoint(x: content.frame.minX + badge.midX, y: content.frame.maxY - badge.midY)
            let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
            hit = number == stage.window.windowNumber ? "stage" : (number == overlay.panel.windowNumber ? "overlay" : "another window")
            if hit == "overlay" { found.append("a click on a note would land on the overlay") }
        }
        if lobbyPanel.shown != nil, model.state.phase != .noGame { found.append("the champion select panel shows during a game") }
        if NSApp.isActive { found.append("Mayhem became the active app") }
        if overlayIsKey { found.append("the overlay became the key window") }
        if frontmostIsMayhem { found.append("Mayhem became the frontmost app") }
        if !overlay.panel.ignoresMouseEvents { found.append("the overlay takes mouse events") }

        if expectation.overlayShown, let truth {
            let shown = content?.slots ?? []
            for slot in truth.indices where truth[slot] != nil {
                if !shown.indices.contains(slot) || shown[slot] == nil { missedCards += 1 }
            }
        }
        let cpu = ProcessUsage.cpuSeconds()
        let percent = (cpu - lastCPU.seconds) / max(now - lastCPU.at, 0.001) * 100
        lastCPU = (now, cpu)
        cpuSamples.append(percent)
        let memory = ProcessUsage.memoryMB()
        memoryWorst = max(memoryWorst, memory)

        checks.append(RehearsalReport.Check(
            section: section, line: line.number, step: line.text, passed: found.isEmpty, problems: found,
            phase: model.state.phase.rawValue, overlayVisible: content != nil,
            shown: content?.slots.map { $0?.augmentID } ?? [], onStage: truth ?? [],
            frameMatchesStage: content == nil || overlay.panel.frame == stage.window.frame,
            appActive: NSApp.isActive, overlayIsKey: overlayIsKey, frontmostIsMayhem: frontmostIsMayhem,
            clicksPassThrough: overlay.panel.ignoresMouseEvents, hitTest: hit,
            latencyMs: latency, cpuPercent: percent, memoryMB: memory, waitMs: waitMs, captureMs: captureMs, readMs: readMs
        ))
        for problem in found {
            fail(line, problem)
        }
    }
}
