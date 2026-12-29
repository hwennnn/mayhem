import AppKit
import MayhemCore

struct LaunchOptions: Equatable {
    var demo = false
    var screenshotPath: String?
    var screenshot: Screenshots.Request?
    var selfTest = false
    var rehearse = false
    var rehearseClicks = false
    var reportPath: String?
    var seed: UInt64?
    var assumeNoPermission = false
    var diagnostics = false
    var json = false
    var readImagePath: String?

    static let usage = """
    usage: Mayhem [--demo] [--assume-no-permission]
           Mayhem --self-test [--json]
           Mayhem --diagnostics [--json]
           Mayhem --read-image <picture.png>
           Mayhem --rehearse-clicks
           Mayhem --rehearse [--report <path.json>] [--seed <number>]
           Mayhem --demo-screenshot <path.png>
           Mayhem --screenshot <view> <path.png> [--size <width>x<height>] [--appearance light|dark] [--no-art]
           views: \(ScreenshotView.allCases.map(\.rawValue).joined(separator: ", "))
    """

    /// Returns nil when an option is unknown or is missing its value.
    static func parse(_ arguments: [String]) -> LaunchOptions? {
        var options = LaunchOptions()
        var rest = arguments.dropFirst()
        var size: CGSize?
        var dark: Bool?
        var noArt = false
        func value() -> String? {
            guard let next = rest.popFirst(), !next.hasPrefix("--") else { return nil }
            return next
        }
        while let argument = rest.popFirst() {
            switch argument {
            case "--demo":
                options.demo = true
            case "--self-test":
                options.selfTest = true
            case "--rehearse-clicks": options.rehearseClicks = true
            case "--rehearse":
                options.rehearse = true
            case "--diagnostics":
                options.diagnostics = true
            case "--json":
                options.json = true
            case "--no-art":
                noArt = true
            case "--assume-no-permission":
                options.assumeNoPermission = true
            case "--demo-screenshot":
                guard let path = value() else { return nil }
                options.screenshotPath = path
            case "--screenshot":
                guard let view = value().flatMap(ScreenshotView.init(rawValue:)), let path = value() else { return nil }
                options.screenshot = Screenshots.Request(view: view, path: path)
            case "--size":
                let numbers = (value() ?? "").split(separator: "x").map { Double($0) }
                guard numbers.count == 2, let width = numbers[0], let height = numbers[1], width >= 320, height >= 240 else { return nil }
                size = CGSize(width: width, height: height)
            case "--appearance":
                guard let name = value(), ["light", "dark"].contains(name) else { return nil }
                dark = name == "dark"
            case "--read-image":
                guard let path = value() else { return nil }
                options.readImagePath = path
            case "--report":
                guard let path = value() else { return nil }
                options.reportPath = path
            case "--seed":
                guard let seed = value().flatMap(UInt64.init) else { return nil }
                options.seed = seed
            default:
                // Launch Services adds its own arguments (for example -psn); only reject ours.
                if argument.hasPrefix("--") { return nil }
            }
        }
        if options.reportPath != nil || options.seed != nil, !options.rehearse { return nil }
        if size != nil || dark != nil || noArt, options.screenshot == nil { return nil }
        if options.json, !options.selfTest, !options.diagnostics { return nil }
        options.screenshot?.art = !noArt
        options.screenshot?.size = size
        options.screenshot?.dark = dark ?? true
        return options
    }

    /// Modes that print a result and exit, and so show no menu or window.
    var isHeadless: Bool {
        selfTest || rehearse || rehearseClicks || diagnostics || readImagePath != nil || screenshotPath != nil || screenshot != nil
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Held for as long as the app runs; see where it is set.
    private var fullSpeed: NSObjectProtocol?
    static let openedWindowKey = "hasOpenedMainWindow"

    private let options: LaunchOptions
    private var model: AppModel?
    private var overlay: OverlayController?
    private var checker: ReadinessChecker?
    private var window: MainWindowController?
    private var menu: StatusMenu?
    private var screenshot: DemoScreenshot?
    private var rehearsal: Rehearsal?
    private var lobby: LobbyWatcher?
    private var lobbyPanel: LobbyPanelController?
    private var buildPanel: BuildPanelController?

    init(options: LaunchOptions) {
        self.options = options
    }

    /// Opening the app again while it runs shows its window: there is no Dock icon to click instead.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        window?.show()
        return false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if options.diagnostics {
            // Reads the log file the running app writes; opens no window and asks for nothing.
            let lines: [String] = DiagnosticsDump.lastSession(in: AppDiagnostics.logFile.flatMap { try? String(contentsOf: $0, encoding: .utf8) })
            let output: Data = options.json ? DiagnosticsDump.json(lines) : Data((lines.joined(separator: "\n") + "\n").utf8)
            FileHandle.standardOutput.write(output)
            exit(0)
        }
        let log = options.isHeadless ? DiagnosticsLog() : AppDiagnostics.fileLog()
        let store: ContentStore
        do {
            store = try ContentStore.bundled()
        } catch {
            AppDiagnostics.recordVersions(in: log, contentPatch: nil)
            log.record(.failure(.contentLoadFailed))
            fail("Mayhem could not load its notes.")
        }
        AppDiagnostics.recordVersions(in: log, contentPatch: store.patch)

        if options.rehearseClicks {
            Task {
                do {
                    try await FastClickTrial.run(store: store)
                    exit(0)
                } catch {
                    fail("Click rehearsal needs Screen Recording access and a visible synthetic stage.")
                }
            }
            return
        }

        if options.rehearse {
            rehearse(store: store, log: log)
            return
        }

        if let path = options.readImagePath {
            Task {
                let text = await ImageReading.report(path: path, store: store)
                FileHandle.standardOutput.write(Data(((text ?? "Mayhem: could not open that picture.") + "\n").utf8))
                exit(text == nil ? 1 : 0)
            }
            return
        }

        if let request = options.screenshot {
            Task { await Screenshots.run(request, store: store, log: log) }
            return
        }

        // Headless runs stay offline: no icon or tier downloads, and nothing from them lands in a picture.
        let icons = options.isHeadless ? IconCache(store: nil) : IconCache.standard(for: store)
        let model = AppModel(store: store, log: log, icons: icons, offscreen: options.isHeadless)
        if !options.isHeadless {
            model.augmentTiers = AugmentTiers(store: store, directory: IconCache.cacheDirectory)
            // Mayhem has no window in front during a game, and macOS slows such apps down. Reading a pick late is
            // the one thing the app must not do, so it asks to be kept at full speed for as long as it runs.
            fullSpeed = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .latencyCritical], reason: "Reading the augment picker as soon as it opens"
            )
        }
        let overlay = OverlayController(model: model, offscreen: options.isHeadless)
        let checker = ReadinessChecker(model: model, overlay: overlay)
        self.model = model
        self.overlay = overlay
        self.checker = checker
        if options.assumeNoPermission {
            model.permissionOverride = .missing
        }

        if options.selfTest {
            model.start()
            Task { await self.selfTest(model: model, checker: checker) }
            return
        }
        if let path = options.screenshotPath {
            screenshot = DemoScreenshot(model: model, overlay: overlay, path: path)
            model.setDemo(true)
            model.start()
            return
        }

        // The builds stay up all game in a panel of their own, so the overlay over the cards leaves them out.
        overlay.drawsBuilds = false
        buildPanel = BuildPanelController(model: model)

        let tiers = AppTiers.cached(store: store)
        let lobby = LobbyWatcher(model: model, tiers: tiers)
        lobbyPanel = LobbyPanelController(watcher: lobby, icons: icons)
        self.lobby = lobby
        // Tier labels are fetched once per patch, off the main path; until then every champion is Unranked.
        Task { await tiers.refreshIfNeeded() }
        let window = MainWindowController(model: model, checker: checker, tiers: tiers, lobby: lobby)
        self.window = window
        menu = StatusMenu(model: model) { window.show() }
        model.setDemo(options.demo)
        model.start()
        lobby.start()
        if !options.demo, !UserDefaults.standard.bool(forKey: Self.openedWindowKey) {
            UserDefaults.standard.set(true, forKey: Self.openedWindowKey)
            window.show()
        }
    }

    /// `--self-test`: the readiness checks as text. Exit 0 only when none failed.
    private func selfTest(model: AppModel, checker: ReadinessChecker) async {
        let deadline = model.now + 3
        while model.state.api == nil, model.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        await checker.runTests(includeOverlay: true)
        let items = checker.items
        if options.json {
            FileHandle.standardOutput.write(Readiness.json(items))
        } else {
            FileHandle.standardOutput.write(Data(Readiness.text(items).utf8))
            for problem in model.store.validate() {
                FileHandle.standardOutput.write(Data("  content: \(problem)\n".utf8))
            }
        }
        exit(Readiness.hasFailure(items) ? 1 : 0)
    }

    /// `--rehearse`: the real loop against a fake Live Client server and a drawn stage window.
    private func rehearse(store: ContentStore, log: DiagnosticsLog) {
        let server = FakeLiveServer()
        let seed = options.seed ?? UInt64(Date().timeIntervalSince1970)
        let variables = RehearsalCast.variables(store: store, seed: seed)
        let scenario: Scenario
        let endpoint: LiveEndpoint
        do {
            try server.start()
            scenario = try Scenario.parse(RehearsalScript.standard, variables: variables)
            guard let loopback = LiveEndpoint(baseURL: server.baseURL) else {
                fail("Mayhem: the fake Live Client address was not accepted as loopback.")
            }
            endpoint = loopback
        } catch {
            fail("Mayhem: the rehearsal could not start: \(error)")
        }

        // The rehearsal keeps the noisy backdrop: it is the harder picture to read.
        let stage = Stage(scene: .combat, backdrop: .busy)
        guard stage.fitting(Stage.defaultSize) != nil else {
            fail("Mayhem: the rehearsal needs a screen of at least 1280x720 points.")
        }
        // Permission is only ever checked here, never asked for.
        let realCapture = ScreenCapture.permission == .granted
        let feed = Feed(
            poll: { await LiveClient.fetchDetailed(from: endpoint) },
            source: StageSource(stage: stage, realCapture: realCapture),
            simulation: true
        )
        let model = AppModel(store: store, log: log, icons: IconCache(store: nil), feed: feed)
        let overlay = OverlayController(model: model)
        // The mock League client: hidden until the script opens a lobby. Tiers stay offline: every row is Unranked.
        let lobbyStage = LobbyStage(scene: .clientPage(names: []), realCapture: realCapture, backdrop: .stress)
        lobbyStage.window.orderOut(nil)
        let lobby = LobbyWatcher(model: model, tiers: NoTiers(), source: lobbyStage, defaults: UserDefaults(suiteName: "app.mayhem.overlay.rehearsal") ?? .standard)
        lobby.enabled = true
        let lobbyPanel = LobbyPanelController(watcher: lobby, icons: model.icons)
        self.lobby = lobby
        self.lobbyPanel = lobbyPanel
        let rehearsal = Rehearsal(
            model: model, overlay: overlay, stage: stage, lobbyStage: lobbyStage, lobby: lobby, lobbyPanel: lobbyPanel, server: server, scenario: scenario, seed: seed,
            champions: (1...RehearsalScript.champions).compactMap { variables["c\($0)"]?.replacingOccurrences(of: "_", with: " ") },
            realCapture: realCapture
        )
        self.model = model
        self.overlay = overlay
        self.rehearsal = rehearsal
        model.start()
        lobby.start()

        let reportPath = options.reportPath
        Task {
            let report = await rehearsal.run()
            stage.close()
            lobbyStage.close()
            server.stop()
            FileHandle.standardOutput.write(Data(report.summary.utf8))
            if let reportPath {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                do {
                    let url = URL(fileURLWithPath: reportPath)
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try encoder.encode(report).write(to: url)
                } catch {
                    FileHandle.standardError.write(Data("Mayhem: could not write the report: \(error.localizedDescription)\n".utf8))
                    exit(1)
                }
            }
            exit(report.passed ? 0 : 1)
        }
    }

    private func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("\(message)\n".utf8))
        if !options.isHeadless {
            let alert = NSAlert()
            alert.messageText = message
            alert.runModal()
        }
        exit(1)
    }
}

@main
enum Main {
    @MainActor
    static func main() {
        guard let options = LaunchOptions.parse(CommandLine.arguments) else {
            FileHandle.standardError.write(Data("\(LaunchOptions.usage)\n".utf8))
            exit(2)
        }
        let application = NSApplication.shared
        let delegate = AppDelegate(options: options)
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        application.run()
    }
}
