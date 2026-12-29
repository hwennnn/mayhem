import AppKit
import Foundation
import MayhemCore

enum CheckState: String, Equatable, Codable {
    /// Fine as it is.
    case ok
    /// Nothing wrong; waiting for something that happens later, like the game starting.
    case waiting
    /// Not run, or not possible yet.
    case notRun
    /// Something that will stop the overlay working in a game.
    case failed
}

struct ReadinessItem: Equatable, Identifiable {
    enum Kind: String, CaseIterable {
        case content, permission, league, capture, reader, overlay
    }

    let kind: Kind
    let title: String
    let detail: String
    let state: CheckState

    var id: Kind { kind }
}

enum LeagueStatus: Equatable {
    case notRunning
    case clientOpen
    case gameNotAnswering
    case loading
    case inGame(mode: String, level: Int, offersAugments: Bool)

    static func make(gameRunning: Bool, clientOpen: Bool, phase: GamePhase, snapshot: GameSnapshot?) -> LeagueStatus {
        if let snapshot, phase == .inGame || phase == .picker {
            return .inGame(
                mode: snapshot.gameMode, level: snapshot.level,
                offersAugments: GameModeKind(gameMode: snapshot.gameMode).offersAugments
            )
        }
        if phase == .loading { return .loading }
        if gameRunning { return .gameNotAnswering }
        return clientOpen ? .clientOpen : .notRunning
    }
}

enum TestResult: Equatable {
    case notRun
    case running
    case passed(String)
    case failed(String)
    /// Cannot run right now, with the reason.
    case unavailable(String)
}

struct ReadinessInput: Equatable {
    struct Content: Equatable {
        var patch: String
        var augments: Int
        var champions: Int
        var problems: Int
    }

    var content: Content?
    var permission: ScreenPermission = .missing
    var league: LeagueStatus = .notRunning
    var capture: TestResult = .notRun
    var reader: TestResult = .notRun
    var overlay: TestResult = .notRun
}

enum Readiness {
    static let restartHint = "After turning it on, quit and reopen Mayhem."

    static func items(_ input: ReadinessInput) -> [ReadinessItem] {
        [content(input.content), permission(input.permission), league(input.league),
         test(.capture, "Capture test", input.capture), test(.reader, "Card reader self-test", input.reader),
         test(.overlay, "Overlay test", input.overlay)]
    }

    static func hasFailure(_ items: [ReadinessItem]) -> Bool {
        items.contains { $0.state == .failed }
    }

    static func text(_ items: [ReadinessItem]) -> String {
        items.map { item in
            "[\(label(item.state))] \(item.title): \(item.detail)"
        }.joined(separator: "\n") + "\n"
    }

    /// `--self-test --json`: one object, stable ids, nothing else on stdout.
    struct Report: Codable, Equatable {
        struct Row: Codable, Equatable {
            var id: String
            var state: String
            var detail: String
        }

        var schema = 1
        var ok: Bool
        var rows: [Row]
    }

    static func rowID(_ kind: ReadinessItem.Kind) -> String {
        switch kind {
        case .content: return "notes"
        case .permission: return "screenRecording"
        case .league: return "league"
        case .capture: return "captureTest"
        case .reader: return "cardReader"
        case .overlay: return "overlayTest"
        }
    }

    static func report(_ items: [ReadinessItem]) -> Report {
        let rows: [Report.Row] = items.map { Report.Row(id: rowID($0.kind), state: $0.state.rawValue, detail: $0.detail) }
        return Report(ok: !hasFailure(items), rows: rows)
    }

    static func json(_ items: [ReadinessItem]) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data: Data = (try? encoder.encode(report(items))) ?? Data("{}".utf8)
        return data + Data("\n".utf8)
    }

    static func label(_ state: CheckState) -> String {
        switch state {
        case .ok: return "ok"
        case .waiting: return "waiting"
        case .notRun: return "not run"
        case .failed: return "FAILED"
        }
    }

    private static func content(_ content: ReadinessInput.Content?) -> ReadinessItem {
        guard let content else {
            return ReadinessItem(kind: .content, title: "Notes", detail: "Could not be loaded.", state: .failed)
        }
        let counts = "Patch \(PatchName.display(content.patch)): \(content.augments) augments, \(content.champions) champions with notes."
        if content.problems > 0 {
            return ReadinessItem(kind: .content, title: "Notes", detail: "\(counts) \(content.problems) content problems.", state: .failed)
        }
        return ReadinessItem(kind: .content, title: "Notes", detail: counts, state: .ok)
    }

    private static func permission(_ permission: ScreenPermission) -> ReadinessItem {
        switch permission {
        case .granted:
            return ReadinessItem(kind: .permission, title: "Screen Recording", detail: "Granted.", state: .ok)
        case .missing:
            return ReadinessItem(kind: .permission, title: "Screen Recording", detail: "Not granted. \(restartHint)", state: .failed)
        }
    }

    private static func league(_ status: LeagueStatus) -> ReadinessItem {
        let title = "League"
        switch status {
        case .notRunning:
            return ReadinessItem(kind: .league, title: title, detail: "Waiting for League.", state: .waiting)
        case .clientOpen:
            return ReadinessItem(kind: .league, title: title, detail: "Client open, no game yet.", state: .waiting)
        case .gameNotAnswering:
            return ReadinessItem(kind: .league, title: title, detail: "Game running, but it is not answering yet.", state: .waiting)
        case .loading:
            return ReadinessItem(kind: .league, title: title, detail: "Game loading.", state: .waiting)
        case let .inGame(mode, level, offersAugments):
            let name = mode.isEmpty ? "unknown" : mode
            let detail = "In game: mode \(name), level \(level)." + (offersAugments ? "" : " This mode has no augments, so nothing is read.")
            return ReadinessItem(kind: .league, title: title, detail: detail, state: .ok)
        }
    }

    private static func test(_ kind: ReadinessItem.Kind, _ title: String, _ result: TestResult) -> ReadinessItem {
        switch result {
        case .notRun:
            return ReadinessItem(kind: kind, title: title, detail: "Not run yet.", state: .notRun)
        case .running:
            return ReadinessItem(kind: kind, title: title, detail: "Running.", state: .notRun)
        case .passed(let detail):
            return ReadinessItem(kind: kind, title: title, detail: detail, state: .ok)
        case .failed(let detail):
            return ReadinessItem(kind: kind, title: title, detail: detail, state: .failed)
        case .unavailable(let detail):
            return ReadinessItem(kind: kind, title: title, detail: detail, state: .notRun)
        }
    }
}

/// Runs the checks behind the readiness list. The main window and `--self-test` share it.
@MainActor
final class ReadinessChecker: ObservableObject {
    static let overlayTestSeconds: TimeInterval = 4

    @Published private(set) var input = ReadinessInput()

    private let model: AppModel
    private let overlay: OverlayController

    init(model: AppModel, overlay: OverlayController) {
        self.model = model
        self.overlay = overlay
        let store = model.store
        input.content = ReadinessInput.Content(
            patch: store.patch, augments: store.augments.count,
            champions: store.champions.filter(\.hasProfile).count, problems: store.validate().count + (model.fit.available ? 0 : 1)
        )
        refresh()
    }

    var items: [ReadinessItem] {
        Readiness.items(input)
    }

    /// The cheap part: permission and what League is doing. Safe to call on a timer while the window is open.
    func refresh() {
        model.refreshPermission()
        let running = GameApp.running()
        input.permission = model.state.permission
        input.league = model.state.simulation ? .notRunning : LeagueStatus.make(
            gameRunning: running.game != nil, clientOpen: running.clientOpen,
            phase: model.state.phase, snapshot: model.state.snapshot
        )
    }

    func runTests(includeOverlay: Bool) async {
        refresh()
        await testReader()
        await testCapture()
        if includeOverlay {
            await testOverlay()
        }
    }

    /// Draws a mock picker in memory and reads it back with the real reader.
    func testReader() async {
        input.reader = .running
        let image = MockPicker.render(.picker(names: Stage.demoNames), size: Stage.defaultSize, scale: 1.6)
        let detailed = await CardReader.readDetailed(image, matcher: NameMatcher(augments: model.store.augments))
        let expected = Stage.demoNames.compactMap { name in model.store.augments.first { $0.name == name }?.id }
        let read = detailed.reading?.cards.map(\.augmentID) ?? []
        let detail = "\(read.count) of \(expected.count) cards in \(detailed.stats.durationMs) ms."
        input.reader = read == expected ? .passed("Read \(detail)") : .failed("Read \(detail)")
    }

    /// Takes one frame of the game window. Only possible with the permission and a game on screen.
    func testCapture() async {
        guard !model.state.simulation else {
            input.capture = .unavailable("Not run in demo mode.")
            return
        }
        guard model.state.permission == .granted else {
            input.capture = .unavailable("Needs the Screen Recording permission.")
            return
        }
        let source = LiveGameSource()
        guard let place = source.place() else {
            input.capture = .unavailable("Needs a game window on screen.")
            return
        }
        input.capture = .running
        switch await source.capture(place) {
        case .frame(let frame):
            let info = frame.info
            input.capture = .passed(String(
                format: "Window %d x %d pt, captured %d x %d px (%.2fx).",
                Int(info.windowSize.width), Int(info.windowSize.height), info.pixelWidth, info.pixelHeight, info.scale
            ))
        case .failed(let reason):
            input.capture = .failed("Could not capture the game window (\(Self.text(reason))).")
        }
    }

    private static func text(_ reason: FailureReason) -> String {
        switch reason {
        case .noWindow: return "window not found"
        case .captureFailed(let code): return "error \(code)"
        case .permissionMissing: return "permission missing"
        case .contentLoadFailed: return "notes not loaded"
        }
    }

    /// Runs demo mode for a few seconds and checks that all three notes showed.
    func testOverlay() async {
        guard !model.state.simulation else {
            input.overlay = .unavailable("Demo mode is already on.")
            return
        }
        input.overlay = .running
        model.setDemo(true)
        var shown = 0
        let deadline = model.now + Self.overlayTestSeconds
        while model.now < deadline {
            shown = max(shown, overlay.content?.slots.compactMap { $0 }.count ?? 0)
            try? await Task.sleep(for: .milliseconds(100))
        }
        model.setDemo(false)
        input.overlay = shown == SessionTracker.slots
            ? .passed("Showed \(shown) notes over the demo picker.")
            : .failed("Showed \(shown) of \(SessionTracker.slots) notes over the demo picker.")
        refresh()
    }
}
