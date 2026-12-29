import AppKit
import Combine
import MayhemCore
import SwiftUI

/// Where champion select frames come from: the League client window, or a drawn mock lobby.
@MainActor
protocol LobbySource: AnyObject {
    var needsPermission: Bool { get }
    /// True when the League client is the frontmost app. Nothing is read or shown otherwise.
    var isFront: Bool { get }
    func place() -> WindowPlace?
    func capture(_ place: WindowPlace) async -> CGImage?
}

/// The real League client, found as the frontmost app. Only its one window is ever captured.
@MainActor
final class LiveLobbySource: LobbySource {
    let needsPermission = true

    private var client: NSRunningApplication? {
        guard let front = NSWorkspace.shared.frontmostApplication, GameApp.isClient(bundleID: front.bundleIdentifier) else { return nil }
        return front
    }

    var isFront: Bool { client != nil }

    func place() -> WindowPlace? {
        client.flatMap { ScreenCapture.place(ofProcess: $0.processIdentifier) }
    }

    func capture(_ place: WindowPlace) async -> CGImage? {
        if case let .frame(frame) = await ScreenCapture.capture(place) { return frame.image }
        return nil
    }
}

/// A plain window that draws Core's mock lobby. The demo lobby and the rehearsal use it in place of the client.
@MainActor
final class LobbyStage: LobbySource {
    nonisolated static let demoTeam: [String] = ["Ahri", "Jinx", "Leona", "Garen", "Lux"]
    nonisolated static let demoBench: [String] = ["Ashe", "Sona", "Braum"]

    let window: NSWindow
    let realCapture: Bool
    let offscreen: Bool
    /// The script's stand-in for "the client is the frontmost app".
    var front = true
    private(set) var scene: MockLobby.Scene
    private let backdrop: MockBackdrop
    private let view = NSImageView()

    init(
        scene: MockLobby.Scene, realCapture: Bool = false, offscreen: Bool = false,
        size: CGSize = CGSize(width: 1024, height: 576), backdrop: MockBackdrop = .calm
    ) {
        self.scene = scene
        self.backdrop = backdrop
        self.realCapture = realCapture
        self.offscreen = offscreen
        window = LobbyStagePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        (window as? NSPanel)?.hidesOnDeactivate = false
        window.title = "Mayhem demo lobby"
        window.isReleasedWhenClosed = false
        window.hasShadow = false
        window.backgroundColor = .black
        window.animationBehavior = .none
        view.imageScaling = .scaleAxesIndependently
        window.contentView = view
        let screen: CGRect = NSScreen.main?.visibleFrame ?? CGRect(origin: .zero, size: size)
        let x: CGFloat = (screen.minX + 40).rounded()
        let y: CGFloat = (screen.midY - size.height / 2).rounded()
        window.setFrame(CGRect(x: x, y: y, width: size.width, height: size.height), display: false)
        redraw()
        if !offscreen {
            window.orderFrontRegardless()
        }
    }

    func show(_ scene: MockLobby.Scene) {
        self.scene = scene
        redraw()
    }

    private func redraw() {
        let size = window.frame.size
        view.frame = CGRect(origin: .zero, size: size)
        view.image = NSImage(cgImage: MockLobby.render(scene, size: size, scale: window.backingScaleFactor, backdrop: backdrop), size: size)
        window.displayIfNeeded()
    }

    func close() {
        window.orderOut(nil)
        window.close()
    }

    var needsPermission: Bool { realCapture }

    var isFront: Bool {
        front && (offscreen || (window.isVisible && window.isOnActiveSpace))
    }

    func place() -> WindowPlace? {
        WindowPlace(frame: window.frame, layer: window.level.rawValue, windowID: CGWindowID(window.windowNumber))
    }

    func capture(_ place: WindowPlace) async -> CGImage? {
        if realCapture {
            if case let .frame(frame) = await ScreenCapture.capture(place) { return frame.image }
            return nil
        }
        return MockLobby.render(scene, size: window.frame.size, scale: ScreenGeometry.captureScale(window: window.frame.size), backdrop: backdrop)
    }
}

private final class LobbyStagePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// What the champion select panel shows, and the client window it sits beside.
struct LobbyShown: Equatable {
    let content: LobbyContent
    let clientFrame: CGRect
    let clientLayer: Int
}

/// Follows champion select on its own loop, apart from the in-game loop: it only ever runs while
/// no game is answering and the League client is the frontmost app.
@MainActor
final class LobbyWatcher: ObservableObject {
    // While waiting for the client to come forward, just check eligibility. No image is taken.
    static func interval(for idle: Idle?) -> TimeInterval {
        switch idle {
        case nil, .clientNotFront, .noWindow: return 0.5
        case .off, .gameRunning, .permissionMissing: return 2
        }
    }
    static let enabledKey = "showLobbyTiers"

    /// Why the watcher is not reading right now.
    enum Idle: Equatable {
        case off, gameRunning, clientNotFront, permissionMissing, noWindow
    }

    @Published private(set) var shown: LobbyShown?
    @Published private(set) var demo = false
    @Published var enabled: Bool {
        didSet {
            defaults.set(enabled, forKey: Self.enabledKey)
            if !enabled { clear() }
        }
    }
    /// Counters for the rehearsal: readings taken, and readings thrown away because the lobby had ended meanwhile.
    private(set) var readings = 0
    private(set) var discarded = 0
    private(set) var idle: Idle?

    private let model: AppModel
    private let tiers: TierSource
    private let liveSource: LobbySource
    private let defaults: UserDefaults
    private let read: Read
    private var source: LobbySource
    private var stage: LobbyStage?
    private var tracker = LobbyTracker()
    private var epoch = 0
    private var loop: Task<Void, Never>?
    private var subscription: AnyCancellable?
    private var observer: NSObjectProtocol?
    private var reported: DiagnosticEvent?

    /// Writes the watcher's state to the diagnostics log when it changes: a label and two counts.
    private func report(_ label: LobbyLabel, champions: Int = 0, bench: Bool = false) {
        guard !demo else { return }
        let event = DiagnosticEvent.lobby(label, champions: champions, bench: bench)
        if event != reported {
            reported = event
            model.log.record(event)
        }
    }

    private static func label(_ idle: Idle) -> LobbyLabel {
        switch idle {
        case .off: return .off
        case .gameRunning: return .gameRunning
        case .clientNotFront: return .clientNotFront
        case .permissionMissing: return .permissionMissing
        case .noWindow: return .noWindow
        }
    }

    /// Champion icons as prints, made once each as the icons arrive.
    private var benchPrints: [String: BenchReader.Print] = [:]
    private var askedForIcons = false

    /// Adds the benched champions, which the client shows as pictures only, by their likeness to the champion icons.
    private func withBench(_ text: ChampSelectReading, image: CGImage) -> ChampSelectReading {
        if !askedForIcons {
            askedForIcons = true
            model.icons.preload(model.store.champions.map { IconCache.Key.champion($0.id) })
        }
        for (key, icon) in model.icons.images {
            guard case .champion(let id) = key, benchPrints[id] == nil else { continue }
            benchPrints[id] = BenchReader.print(ofIcon: icon)
        }
        let named = Set(text.champions.map(\.championID))
        let bench = BenchReader.read(image, icons: benchPrints).filter { !named.contains($0.championID) }
        return ChampSelectReading(champions: text.champions + bench, benchVisible: true)
    }

    /// Turns a picture of the client into champion names. On-device text recognition unless a test supplies its own.
    typealias Read = (CGImage, ContentStore) async -> ChampSelectReading?

    init(
        model: AppModel, tiers: TierSource, source: LobbySource? = nil, defaults: UserDefaults = .standard,
        read: @escaping Read = ChampSelectReader.read
    ) {
        self.model = model
        self.read = read
        self.tiers = tiers
        self.defaults = defaults
        liveSource = source ?? LiveLobbySource()
        self.source = liveSource
        enabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
    }

    /// The reason not to read, or nil when champion select may be on screen.
    nonisolated static func idleReason(enabled: Bool, phase: GamePhase, hasSnapshot: Bool, clientFront: Bool, permission: ScreenPermission, needsPermission: Bool) -> Idle? {
        if !enabled { return .off }
        if hasSnapshot || phase != .noGame { return .gameRunning }
        if !clientFront { return .clientNotFront }
        if needsPermission, permission != .granted { return .permissionMissing }
        return nil
    }

    func start() {
        guard loop == nil else { return }
        // A game answering ends champion select at once, without waiting for the next tick.
        subscription = model.$state
            .map { $0.snapshot != nil || $0.phase != .noGame }
            .removeDuplicates()
            .sink { [weak self] running in
                if running { self?.clear() }
            }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.frontChanged() }
        }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.tick()
                try? await Task.sleep(for: .seconds(Self.interval(for: self.idle)))
            }
        }
    }

    /// Another app came forward: the panel goes at once when it was the client that lost the front.
    func frontChanged() {
        if !source.isFront { clear() }
    }

    /// Shows or hides a drawn mock lobby, read through the same path as the real client.
    func setDemo(_ on: Bool) {
        guard on != demo else { return }
        stage?.close()
        stage = on ? LobbyStage(scene: .lobby(team: LobbyStage.demoTeam, bench: LobbyStage.demoBench)) : nil
        source = stage ?? liveSource
        demo = on
        clear()
        if on {
            Task { await tick() }
        }
    }

    private var idleNow: Idle? {
        let state = model.state
        return Self.idleReason(
            enabled: enabled, phase: state.phase, hasSnapshot: state.snapshot != nil, clientFront: source.isFront,
            permission: state.permission, needsPermission: source.needsPermission
        )
    }

    func tick() async {
        idle = idleNow
        if let idle {
            report(Self.label(idle))
            return clear()
        }
        guard let place = source.place() else {
            idle = .noWindow
            report(.noWindow)
            return clear()
        }
        let started = epoch
        let image = await source.capture(place)
        var reading: ChampSelectReading?
        if let image {
            reading = await read(image, model.store)
            if let text = reading, text.benchVisible {
                reading = withBench(text, image: image)
            }
        } else {
            reading = nil
        }
        // The lobby may have ended while the frame was read: a game started, or the client lost the front.
        guard started == epoch, idleNow == nil else {
            discarded += 1
            return
        }
        readings += 1
        let output = tracker.reading(reading)
        guard output.phase == .champSelect else {
            report(image == nil ? .captureFailed : .notChampSelect)
            if shown != nil { shown = nil }
            return
        }
        report(.champSelect, champions: output.championIDs.count, bench: output.benchVisible)
        let content = LobbyContent.make(championIDs: output.championIDs, store: model.store, tiers: tiers)
        let next = LobbyShown(content: content, clientFrame: place.frame, clientLayer: place.layer)
        if next != shown {
            shown = next
            model.icons.preload(content.rows.map { IconCache.Key.champion($0.id) })
        }
    }

    private func clear() {
        epoch += 1
        tracker = LobbyTracker()
        if shown != nil { shown = nil }
    }
}

/// The champion list beside the client window. The list never takes clicks; a second, tiny panel over
/// "Data: AramMeta" is the only part of the whole app's overlays that does.
@MainActor
final class LobbyPanelController {
    let panel = OverlayPanel()
    let linkPanel = LinkPanel()
    private(set) var shown: LobbyShown?
    var onChange: ((LobbyShown?) -> Void)?

    private let icons: IconCache
    private let offscreen: Bool
    private var host: NSHostingView<LobbyListView>?
    private var subscription: AnyCancellable?

    init(watcher: LobbyWatcher, icons: IconCache, offscreen: Bool = false) {
        self.icons = icons
        self.offscreen = offscreen
        linkPanel.contentView = NSHostingView(rootView: AttributionLink())
        subscription = watcher.$shown.removeDuplicates().sink { [weak self] in self?.show($0) }
    }

    /// Shows fixed content, bypassing the watcher. Tests use this.
    func present(_ shown: LobbyShown) {
        subscription = nil
        show(shown)
    }

    private func show(_ shown: LobbyShown?) {
        self.shown = shown
        defer { onChange?(shown) }
        guard let shown else {
            panel.orderOut(nil)
            linkPanel.orderOut(nil)
            return
        }
        let screen: CGRect = NSScreen.screens.first { $0.frame.intersects(shown.clientFrame) }?.visibleFrame ?? shown.clientFrame
        let frame = LobbyLayout.appKitFrame(window: shown.clientFrame, screen: screen, rows: shown.content.rows.count, more: shown.content.more > 0, roles: shown.content.roleHeight)
        panel.setFrame(frame, display: false)
        linkPanel.setFrame(LobbyLayout.linkFrame(panel: frame), display: false)
        let level = OverlayPanel.level(aboveWindowLayer: shown.clientLayer)
        panel.level = level
        linkPanel.level = NSWindow.Level(rawValue: level.rawValue + 1)
        if let host {
            host.rootView = LobbyListView(content: shown.content, icons: icons)
        } else {
            let host = NSHostingView(rootView: LobbyListView(content: shown.content, icons: icons))
            host.sizingOptions = []
            panel.contentView = host
            self.host = host
        }
        if !offscreen {
            panel.orderFrontRegardless()
            linkPanel.orderFrontRegardless()
        }
    }
}

/// The one interactive region: a clear, non-activating panel the size of the words "Data: AramMeta".
final class LinkPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        // A window with nothing drawn lets clicks fall through to whatever is underneath. The faint
        // backing and the explicit flag make this one take them.
        backgroundColor = NSColor.white.withAlphaComponent(0.02)
        ignoresMouseEvents = false
        hasShadow = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        sharingType = .none
        isReleasedWhenClosed = false
        animationBehavior = .none
        becomesKeyOnlyIfNeeded = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private struct AttributionLink: View {
    var body: some View {
        Button {
            NSWorkspace.shared.open(ChampionTiers.siteURL)
        } label: {
            Color.clear.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(ChampionTiers.attribution)
        .help("Open AramMeta")
    }
}
