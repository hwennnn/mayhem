import AppKit
import MayhemCore
import SwiftUI

/// The views `--screenshot <view> <path>` can draw.
enum ScreenshotView: String, CaseIterable {
    case picker
    case pickerLight = "picker-light"
    case pickerLong = "picker-long"
    case pickerPartial = "picker-partial"
    case buildsMissingIcons = "builds-missing-icons"
    case champSelect = "champ-select"
    case champSelectCrowded = "champ-select-crowded"
    case champSelectUnranked = "champ-select-unranked"
    case mainPlay = "main-play"
    case mainChampions = "main-champions"
    case mainSetup = "main-setup"

    var isOverlay: Bool {
        switch self {
        case .mainPlay, .mainChampions, .mainSetup, .champSelect, .champSelectCrowded, .champSelectUnranked: return false
        default: return true
        }
    }
}

/// What an overlay screenshot shows: the mock scene on the stage and the notes over it.
struct OverlayFixture: Equatable {
    var names: [String]
    var champion: String
    var unreadSlot: Int?
    var backdrop = Stage.Backdrop.busy
    var offline = false

    static func make(_ view: ScreenshotView, store: ContentStore) -> OverlayFixture? {
        let demo = OverlayFixture(names: Stage.demoNames, champion: Stage.demoSnapshot.championName)
        switch view {
        case .picker:
            return demo
        case .pickerLight:
            var fixture = demo
            fixture.backdrop = .light
            return fixture
        case .pickerPartial:
            var fixture = demo
            fixture.unreadSlot = 1
            return fixture
        case .buildsMissingIcons:
            var fixture = demo
            fixture.offline = true
            return fixture
        case .pickerLong:
            return longest(store: store)
        case .mainPlay, .mainChampions, .mainSetup, .champSelect, .champSelectCrowded, .champSelectUnranked:
            return nil
        }
    }

    /// The two cards with the most note text on any champion, and the augment with the longest name.
    static func longest(store: ContentStore) -> OverlayFixture {
        let engine = NoteEngine(store: store)
        let augments = store.augments.filter { $0.effect != nil }
        func length(_ note: CardNote) -> Int { (note.effect?.count ?? 0) + (note.fit.first?.count ?? 0) }
        var best = (champion: Stage.demoSnapshot.championName, names: Array(Stage.demoNames.prefix(2)), total: 0)
        for champion in store.champions where champion.hasProfile {
            let notes = engine.notes(champion: champion.name, augmentIDs: augments.map(\.id)).cards
                .sorted { length($0) > length($1) }.prefix(2)
            let total = notes.reduce(0) { $0 + length($1) }
            if notes.count == 2, total > best.total {
                best = (champion.name, notes.map(\.title), total)
            }
        }
        let longestName = store.augments.filter { !best.names.contains($0.name) }.max { $0.name.count < $1.name.count }?.name
        return OverlayFixture(names: [best.names[0], longestName ?? Stage.demoNames[2], best.names[1]], champion: best.champion)
    }

    func content(store: ContentStore, frame: CGRect) -> OverlayContent {
        let ids = names.compactMap { name in store.augments.first { $0.name == name }?.id }
        let notes = NoteEngine(store: store).notes(champion: champion, augmentIDs: ids)
        let slots = names.enumerated().map { index, name -> OverlayContent.Card? in
            guard index != unreadSlot else { return nil }
            return notes.cards.first { $0.title == name }.map(OverlayContent.card)
        }
        return OverlayContent(
            frame: frame, windowLayer: 0, slots: slots,
            champion: OverlayContent.champion(named: champion, store: store),
            builds: notes.builds.prefix(NoteEngine.maxBuilds).map { OverlayContent.build($0, store: store) },
            simulation: true
        )
    }

    var scene: MockPicker.Scene {
        unreadSlot.map { .pickerUnreadable(names: names, unreadable: $0) } ?? .picker(names: names)
    }
}

/// What a champion select screenshot shows: a drawn mock lobby and the list beside it.
struct LobbyFixture: Equatable {
    var team: [String]
    var bench: [String]
    var ranked = true

    static func make(_ view: ScreenshotView, store: ContentStore) -> LobbyFixture? {
        let ids = store.champions.map(\.id)
        let own = store.champion(named: Stage.demoSnapshot.championName)?.id
        let others = ids.filter { $0 != own }
        func pick(_ count: Int, from start: Int) -> [String] { (0..<count).map { others[(start + $0 * 11) % others.count] } }
        let team = [own].compactMap { $0 } + pick(4, from: 3)
        switch view {
        case .champSelect: return LobbyFixture(team: team, bench: pick(3, from: 60))
        case .champSelectCrowded: return LobbyFixture(team: team, bench: pick(10, from: 60))
        case .champSelectUnranked: return LobbyFixture(team: team, bench: pick(3, from: 60), ranked: false)
        default: return nil
        }
    }
}

/// Draws our own views into a PNG and exits. Nothing is captured from the screen, so no
/// permission is needed, and the picture only ever holds the drawn mock and our own interface.
@MainActor
enum Screenshots {
    struct Request: Equatable {
        var view: ScreenshotView
        var path: String
        var size: CGSize?
        var dark = true
    }

    static func run(_ request: Request, store: ContentStore, log: DiagnosticsLog) async -> Never {
        let image: NSBitmapImageRep?
        if let fixture = OverlayFixture.make(request.view, store: store) {
            image = await overlay(fixture, size: request.size ?? Stage.defaultSize, store: store, log: log)
        } else if let fixture = LobbyFixture.make(request.view, store: store) {
            image = await lobby(fixture, size: request.size ?? Stage.defaultSize, store: store)
        } else {
            image = await main(request, store: store, log: log)
        }
        guard let image else { finish(1, "Mayhem: the view did not render; no screenshot written.") }
        write(image, to: request.path)
    }

    private static func overlay(_ fixture: OverlayFixture, size: CGSize, store: ContentStore, log: DiagnosticsLog) async -> NSBitmapImageRep? {
        let icons = fixture.offline ? IconCache(store: nil) : IconCache.standard(for: store)
        let model = AppModel(store: store, log: log, icons: icons, offscreen: true)
        let overlay = OverlayController(model: model, offscreen: true)
        let stage = Stage(scene: fixture.scene, offscreen: true, backdrop: fixture.backdrop)
        _ = stage.resize(to: size)
        let content = fixture.content(store: store, frame: stage.window.frame)
        overlay.present(content)
        await icons.settle(IconCache.keys(for: content))
        try? await Task.sleep(for: .milliseconds(300))
        guard let base = stage.window.contentView, let notes = overlay.panel.contentView else { return nil }
        return composite([base, notes])
    }

    private static func lobby(_ fixture: LobbyFixture, size: CGSize, store: ContentStore) async -> NSBitmapImageRep? {
        let icons = IconCache.standard(for: store)
        let tiers: TierSource = fixture.ranked ? SampleTiers(store: store) : NoTiers()
        let content = LobbyContent.make(championIDs: fixture.team + fixture.bench, current: fixture.team.first, store: store, tiers: tiers)
        await icons.settle(content.rows.map { .champion($0.id) })
        func names(_ ids: [String]) -> [String] { ids.compactMap { id in store.champions.first { $0.id == id }?.name } }
        let mock = MockLobby.render(.lobby(team: names(fixture.team), bench: names(fixture.bench)), size: size, scale: 2)
        let window = CGRect(origin: .zero, size: size)
        let place = LobbyLayout.make(window: window, screen: window, rows: content.rows.count, more: content.more > 0)
        let view = ZStack(alignment: .topLeading) {
            Image(decorative: mock, scale: 2)
            LobbyListView(content: content, icons: icons)
                .offset(x: place.frame.minX, y: place.frame.minY)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        let host = NSHostingView(rootView: view)
        host.frame = window
        let holder = NSWindow(contentRect: window, styleMask: [.borderless], backing: .buffered, defer: false)
        holder.contentView = host
        try? await Task.sleep(for: .milliseconds(300))
        return composite([host])
    }

    private static func main(_ request: Request, store: ContentStore, log: DiagnosticsLog) async -> NSBitmapImageRep? {
        let icons = IconCache.standard(for: store)
        let model = AppModel(store: store, log: log, icons: icons, offscreen: true)
        model.permissionOverride = .granted
        let overlay = OverlayController(model: model, offscreen: true)
        let checker = ReadinessChecker(model: model, overlay: overlay)
        let tiers = SampleTiers(store: store)
        let section: MainSection
        var champion: String?
        switch request.view {
        case .mainChampions:
            section = .champions
            champion = store.champion(named: Stage.demoSnapshot.championName)?.id
            let rows = ChampionRow.all(store: store, tiers: tiers)
            let builds = rows.first { $0.id == champion }?.builds ?? []
            await icons.settle(rows.prefix(12).map { .champion($0.id) } + builds.flatMap(\.items).compactMap { $0.id.map(IconCache.Key.item) })
        case .mainSetup:
            section = .setup
            await checker.runTests(includeOverlay: false)
        default:
            section = .play
        }

        let size = request.size ?? MainWindowController.defaultSize
        let view = MainView(model: model, checker: checker, tiers: tiers, section: section, initialChampion: champion)
            .frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: request.dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: size)
        window.contentView = host
        try? await Task.sleep(for: .milliseconds(500))
        return composite([host])
    }

    /// Draws the views on top of each other, first at the bottom.
    static func composite(_ views: [NSView]) -> NSBitmapImageRep? {
        let layers = views.compactMap { view -> NSBitmapImageRep? in
            view.layoutSubtreeIfNeeded()
            guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
            view.cacheDisplay(in: view.bounds, to: image)
            return image
        }
        guard let base = layers.first, layers.count == views.count,
              let canvas = NSBitmapImageRep(
                  bitmapDataPlanes: nil, pixelsWide: base.pixelsWide, pixelsHigh: base.pixelsHigh,
                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
              )
        else { return nil }
        canvas.size = base.size
        guard let context = NSGraphicsContext(bitmapImageRep: canvas) else { return nil }
        let bounds = CGRect(origin: .zero, size: base.size)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        for layer in layers {
            layer.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
        }
        NSGraphicsContext.restoreGraphicsState()
        return canvas
    }

    static func write(_ image: NSBitmapImageRep, to path: String) -> Never {
        let url = URL(fileURLWithPath: path)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard let png = image.representation(using: .png, properties: [:]) else {
                finish(1, "Mayhem: could not encode the screenshot.")
            }
            try png.write(to: url)
        } catch {
            finish(1, "Mayhem: could not write the screenshot: \(error.localizedDescription)")
        }
        finish(0, "Wrote \(url.lastPathComponent)")
    }

    nonisolated static func finish(_ code: Int32, _ message: String) -> Never {
        let output = code == 0 ? FileHandle.standardOutput : FileHandle.standardError
        output.write(Data("\(message)\n".utf8))
        exit(code)
    }
}

/// `--demo-screenshot <path>`: the real demo path (stage, reader, notes, overlay) drawn into one PNG.
/// It runs offline, so the picture holds placeholders instead of downloaded icons.
@MainActor
final class DemoScreenshot {
    static let patience: TimeInterval = 30

    private let model: AppModel
    private let overlay: OverlayController
    private let path: String
    private var timer: Timer?
    private let startedAt = ProcessInfo.processInfo.systemUptime

    init(model: AppModel, overlay: OverlayController, path: String) {
        self.model = model
        self.overlay = overlay
        self.path = path
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    private func poll() {
        if overlay.content?.slots.compactMap({ $0 }).count == SessionTracker.slots {
            timer?.invalidate()
            // A moment more so the overlay has laid out its notes.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                MainActor.assumeIsolated { self.write() }
            }
        } else if ProcessInfo.processInfo.systemUptime - startedAt > Self.patience {
            Screenshots.finish(1, "Mayhem: the demo picker was not read; no screenshot written.")
        }
    }

    private func write() {
        guard let demo = model.demoStage?.window.contentView, let notes = overlay.panel.contentView,
              let image = Screenshots.composite([demo, notes])
        else { Screenshots.finish(1, "Mayhem: the overlay did not render; no screenshot written.") }
        Screenshots.write(image, to: path)
    }
}
