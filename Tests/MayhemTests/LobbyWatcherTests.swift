import AppKit
import XCTest
@testable import Mayhem
@testable import MayhemCore

final class LobbyWatcherTests: XCTestCase {
    private var store: ContentStore!

    override func setUpWithError() throws {
        store = try ContentStore.bundled()
    }

    private func defaults() -> UserDefaults {
        let name = "mayhem-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testChampionSelectIsOnlyReadWithNoGameAndTheClientInFront() {
        func reason(enabled: Bool = true, phase: GamePhase = .noGame, snapshot: Bool = false, front: Bool = true,
                    permission: ScreenPermission = .granted, needs: Bool = true) -> LobbyWatcher.Idle? {
            LobbyWatcher.idleReason(enabled: enabled, phase: phase, hasSnapshot: snapshot, clientFront: front, permission: permission, needsPermission: needs)
        }
        XCTAssertNil(reason())
        XCTAssertEqual(reason(enabled: false), .off)
        XCTAssertEqual(reason(phase: .loading), .gameRunning)
        XCTAssertEqual(reason(phase: .inGame), .gameRunning)
        XCTAssertEqual(reason(phase: .picker), .gameRunning)
        XCTAssertEqual(reason(snapshot: true), .gameRunning)
        XCTAssertEqual(reason(front: false), .clientNotFront)
        XCTAssertEqual(reason(permission: .missing), .permissionMissing)
        XCTAssertNil(reason(permission: .missing, needs: false), "the drawn demo lobby needs no permission")
        // A running game wins over everything else: the in-game path is never disturbed.
        XCTAssertEqual(reason(phase: .picker, front: true), .gameRunning)
    }

    @MainActor
    func testMockLobbyIsReadAndClearedWhenTheClientLeavesTheFront() async throws {
        // Reads a drawn lobby with on-device text recognition. Hosted CI runners have no GPU
        // and drop short names ("Lux"), so the exact-names check only runs on a real Mac.
        try XCTSkipIf(ProcessInfo.processInfo.environment["CI"] != nil, "text recognition differs on hosted runners")
        let model = AppModel(store: store, log: DiagnosticsLog(), icons: IconCache(store: nil), offscreen: true)
        let stage = LobbyStage(scene: .lobby(team: LobbyStage.demoTeam, bench: LobbyStage.demoBench), offscreen: true)
        let watcher = LobbyWatcher(model: model, tiers: NoTiers(), source: stage, defaults: defaults())
        XCTAssertTrue(watcher.enabled, "on by default")
        await watcher.tick()
        let shown = try XCTUnwrap(watcher.shown)
        XCTAssertEqual(Set(shown.content.rows.map(\.name)), Set(LobbyStage.demoTeam + LobbyStage.demoBench))
        XCTAssertTrue(shown.content.rows.allSatisfy { $0.tier == .unranked }, "no tier is ever made up")
        XCTAssertEqual(shown.clientFrame, stage.window.frame)

        // Another client page: the panel stays for one miss and goes on the second.
        stage.show(.clientPage(names: ["Ahri", "Jinx"]))
        await watcher.tick()
        XCTAssertNotNil(watcher.shown)
        await watcher.tick()
        XCTAssertNil(watcher.shown)

        stage.show(.lobby(team: LobbyStage.demoTeam, bench: []))
        await watcher.tick()
        XCTAssertEqual(watcher.shown?.content.rows.count, LobbyStage.demoTeam.count)
        stage.front = false
        watcher.frontChanged()
        XCTAssertNil(watcher.shown, "gone at once when the client loses the front")
        await watcher.tick()
        XCTAssertNil(watcher.shown)
        XCTAssertEqual(watcher.idle, .clientNotFront)

        stage.front = true
        watcher.enabled = false
        await watcher.tick()
        XCTAssertNil(watcher.shown)
        XCTAssertEqual(watcher.idle, .off)
        stage.close()
    }

    @MainActor
    func testTheOnlyInteractiveRegionIsTheAttributionLink() throws {
        let model = AppModel(store: store, log: DiagnosticsLog(), icons: IconCache(store: nil), offscreen: true)
        let watcher = LobbyWatcher(model: model, tiers: NoTiers(), source: LobbyStage(scene: .clientPage(names: []), offscreen: true), defaults: defaults())
        let controller = LobbyPanelController(watcher: watcher, icons: model.icons, offscreen: true)
        let content = LobbyContent.make(championIDs: ["Ahri", "Jinx", "Leona"], store: store, tiers: NoTiers())
        controller.present(LobbyShown(content: content, clientFrame: CGRect(x: 100, y: 100, width: 1024, height: 576), clientLayer: 0))

        XCTAssertTrue(controller.panel.ignoresMouseEvents, "the list is click-through")
        XCTAssertFalse(controller.panel.canBecomeKey)
        XCTAssertFalse(controller.linkPanel.ignoresMouseEvents, "the link takes the click")
        XCTAssertFalse(controller.linkPanel.canBecomeKey)
        XCTAssertFalse(controller.linkPanel.canBecomeMain)
        XCTAssertTrue(controller.linkPanel.styleMask.contains(.nonactivatingPanel))
        XCTAssertTrue(controller.panel.frame.contains(controller.linkPanel.frame))
        XCTAssertLessThanOrEqual(controller.linkPanel.frame.height, 14)
        XCTAssertLessThanOrEqual(controller.linkPanel.frame.width, 96)
        XCTAssertGreaterThan(controller.linkPanel.level.rawValue, controller.panel.level.rawValue)

        let overlay = OverlayController(model: model, offscreen: true)
        XCTAssertTrue(overlay.panel.ignoresMouseEvents, "the in-game overlay has no interactive region at all")
    }

    func testLobbyPanelSitsBesideTheClientInAppKitCoordinates() {
        let screen = CGRect(x: 0, y: 0, width: 1728, height: 1080)
        let client = CGRect(x: 100, y: 200, width: 1024, height: 576)
        let frame = LobbyLayout.appKitFrame(window: client, screen: screen, rows: 8, more: false)
        XCTAssertEqual(frame.minX, client.maxX + LobbyLayout.inset)
        XCTAssertEqual(frame.maxY, client.maxY - LobbyLayout.inset)
        XCTAssertEqual(frame.width, LobbyLayout.width)
        let wide = LobbyLayout.appKitFrame(window: CGRect(x: 0, y: 0, width: 1700, height: 900), screen: screen, rows: 8, more: false)
        XCTAssertEqual(wide.maxX, 1700 - LobbyLayout.inset, "inside the top-right corner when the screen has no room")
        let link = LobbyLayout.linkFrame(panel: frame)
        XCTAssertTrue(frame.contains(link))
    }
}

final class MachineOutputTests: XCTestCase {
    func testSelfTestJSONHasStableIDsAndStates() throws {
        let items: [ReadinessItem] = [
            ReadinessItem(kind: .content, title: "Notes", detail: "Patch 16.24.", state: .ok),
            ReadinessItem(kind: .permission, title: "Screen Recording", detail: "Not granted.", state: .failed),
            ReadinessItem(kind: .league, title: "League", detail: "Waiting.", state: .waiting),
            ReadinessItem(kind: .capture, title: "Capture test", detail: "Needs a window.", state: .notRun),
            ReadinessItem(kind: .reader, title: "Card reader self-test", detail: "Read 3 of 3.", state: .ok),
            ReadinessItem(kind: .overlay, title: "Overlay test", detail: "Not run yet.", state: .notRun),
        ]
        let data = Readiness.json(items)
        let report = try JSONDecoder().decode(Readiness.Report.self, from: data)
        XCTAssertEqual(report.schema, 1)
        XCTAssertFalse(report.ok)
        XCTAssertEqual(report.rows.map(\.id), ["notes", "screenRecording", "league", "captureTest", "cardReader", "overlayTest"])
        XCTAssertEqual(report.rows.map(\.state), ["ok", "failed", "waiting", "notRun", "ok", "notRun"])
        XCTAssertEqual(report.rows[1].detail, "Not granted.")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["schema", "ok", "rows"])
        XCTAssertEqual(String(decoding: data, as: UTF8.self).filter { $0 == "\n" }.count, 1, "one object on one line")
        XCTAssertTrue(Readiness.report(items.filter { $0.state != .failed }).ok)
        XCTAssertEqual(Set(ReadinessItem.Kind.allCases.map(Readiness.rowID)).count, ReadinessItem.Kind.allCases.count)
    }

    func testDiagnosticsDumpIsTheNewestSession() throws {
        let text = """
        Mayhem diagnostics, launched 2026-01-01T00:00:00Z
        +00000.005 versions app=0.1.0 content=16.24 os=26.5.1
        Mayhem diagnostics, launched 2026-01-02T00:00:00Z
        +00000.011 permission granted
        +00000.140 api refused 6ms
        """
        let lines = DiagnosticsDump.lastSession(in: text)
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines.first, "Mayhem diagnostics, launched 2026-01-02T00:00:00Z")
        XCTAssertEqual(DiagnosticsDump.lastSession(in: nil), ["Mayhem diagnostics: nothing recorded yet"])
        XCTAssertEqual(DiagnosticsDump.lastSession(in: ""), ["Mayhem diagnostics: nothing recorded yet"])

        let long: [String] = ["Mayhem diagnostics, launched X"] + (0..<1000).map { "+\($0) api ok 1ms" }
        let capped = DiagnosticsDump.lastSession(in: long.joined(separator: "\n"))
        XCTAssertEqual(capped.count, DiagnosticsDump.maxLines)
        XCTAssertEqual(capped.first, "Mayhem diagnostics, launched X")
        XCTAssertEqual(capped.last, "+999 api ok 1ms")

        let report = try JSONDecoder().decode(DiagnosticsDump.Report.self, from: DiagnosticsDump.json(lines))
        XCTAssertEqual(report.schema, 1)
        XCTAssertEqual(report.events, lines)
    }

    func testMachineFlagsParse() {
        XCTAssertEqual(LaunchOptions.parse(["Mayhem", "--self-test", "--json"]), LaunchOptions(selfTest: true, json: true))
        XCTAssertEqual(LaunchOptions.parse(["Mayhem", "--diagnostics"]), LaunchOptions(diagnostics: true))
        XCTAssertEqual(LaunchOptions.parse(["Mayhem", "--diagnostics", "--json"]), LaunchOptions(diagnostics: true, json: true))
        XCTAssertTrue(LaunchOptions(diagnostics: true).isHeadless)
        XCTAssertNil(LaunchOptions.parse(["Mayhem", "--json"]), "--json needs a command")
        XCTAssertNil(LaunchOptions.parse(["Mayhem", "--rehearse", "--json"]))
        XCTAssertNil(LaunchOptions.parse(["Mayhem", "--no-art"]))
        XCTAssertEqual(LaunchOptions.parse(["Mayhem", "--screenshot", "picker", "p.png", "--no-art"])?.screenshot?.art, false)
        XCTAssertEqual(LaunchOptions.parse(["Mayhem", "--screenshot", "picker", "p.png"])?.screenshot?.art, true)
    }

    /// Runs the built binary: an unknown flag or a missing value is exit 2 with a message on stderr,
    /// and `--diagnostics --json` is exit 0 with one JSON object on stdout.
    func testExitCodesOfTheBuiltBinary() throws {
        let binary = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("Mayhem")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: binary.path), "the Mayhem binary is not built next to the tests")
        func run(_ arguments: [String]) throws -> (code: Int32, out: Data, err: Data) {
            let process = Process()
            process.executableURL = binary
            process.arguments = arguments
            let out = Pipe()
            let err = Pipe()
            process.standardOutput = out
            process.standardError = err
            try process.run()
            let outData = out.fileHandleForReading.readDataToEndOfFile()
            let errData = err.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (process.terminationStatus, outData, errData)
        }
        for arguments in [["--nonsense"], ["--report"], ["--screenshot", "picker"], ["--seed", "x", "--rehearse"]] {
            let result = try run(arguments)
            XCTAssertEqual(result.code, 2, arguments.joined(separator: " "))
            XCTAssertTrue(result.out.isEmpty)
            XCTAssertTrue(String(decoding: result.err, as: UTF8.self).contains("usage: Mayhem"))
        }
        let diagnostics = try run(["--diagnostics", "--json"])
        XCTAssertEqual(diagnostics.code, 0)
        let report = try JSONDecoder().decode(DiagnosticsDump.Report.self, from: diagnostics.out)
        XCTAssertEqual(report.schema, 1)
        XCTAssertFalse(report.events.isEmpty)
        let text = try run(["--diagnostics"])
        XCTAssertEqual(text.code, 0)
        XCTAssertTrue(String(decoding: text.out, as: UTF8.self).hasPrefix("Mayhem diagnostics"))
    }
}
