import AppKit
import MayhemCore
import SwiftUI

/// The views `--screenshot <view> <path>` can draw.
enum ScreenshotView: String, CaseIterable {
    case picker
    case pickerLight = "picker-light"
    case pickerLong = "picker-long"
    case pickerPartial = "picker-partial"
    case pickerFour = "picker-four"
    case buildsMissingIcons = "builds-missing-icons"
    case champSelect = "champ-select"
    case champSelectCrowded = "champ-select-crowded"
    case champSelectUnranked = "champ-select-unranked"
    case mainPlay = "main-play"
    case mainChampions = "main-champions"
    case mainSetup = "main-setup"
}

/// What an overlay screenshot shows: the mock scene on the stage and the notes over it.
struct OverlayFixture: Equatable {
    var names: [String]
    var champion: String
    var unreadSlot: Int?
    var backdrop = Stage.Backdrop.calm
    var offline = false
    /// A letter per card, best first in standing. The pictures use fixed letters, not fetched ones.
    var grades: [AugmentGrade?] = [.s, .b, .d]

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
        case .pickerFour:
            // An offer from a real game: four cards.
            return OverlayFixture(
                names: ["Ultimate Recursion", "Slime Time", "FireFox", "Erosion"], champion: "Jarvan IV", grades: [.c, .a, .b, nil]
            )
        case .pickerLong:
            return longest(store: store)
        case .mainPlay, .mainChampions, .mainSetup, .champSelect, .champSelectCrowded, .champSelectUnranked:
            return nil
        }
    }

    /// The longest fit note in the content with its champion, next to the augment with the longest
    /// effect and the one with the longest name.
    static func longest(store: ContentStore) -> OverlayFixture {
        let engine = NoteEngine(store: store)
        let augments = store.augments.filter { $0.effect != nil }
        let ids = augments.map(\.id)
        var champion: String = Stage.demoSnapshot.championName
        var fitName: String = Stage.demoNames[0]
        var fitLength = 0
        for profile in store.champions where profile.hasProfile {
            for note in engine.notes(champion: profile.name, augmentIDs: ids).cards {
                let length: Int = note.fit.first?.count ?? 0
                if length > fitLength {
                    fitLength = length
                    fitName = note.title
                    champion = profile.name
                }
            }
        }
        let others = augments.filter { $0.name != fitName }
        let effectName: String = others.max { ($0.effect?.count ?? 0) < ($1.effect?.count ?? 0) }?.name ?? Stage.demoNames[1]
        let rest = others.filter { $0.name != effectName }
        let longName: String = rest.max { $0.name.count < $1.name.count }?.name ?? Stage.demoNames[2]
        return OverlayFixture(names: [fitName, effectName, longName], champion: champion)
    }

    func content(store: ContentStore, frame: CGRect) -> OverlayContent {
        let ids = names.compactMap { name in store.augments.first { $0.name == name }?.id }
        let notes = NoteEngine(store: store).notes(champion: champion, augmentIDs: ids)
        let shownChampion = OverlayContent.champion(named: champion, store: store)
        var ratings: [AugmentRating?] = []
        var slots = names.enumerated().map { index, name -> OverlayContent.Card? in
            guard index != unreadSlot, var card = notes.cards.first(where: { $0.title == name }).map(OverlayContent.card) else {
                ratings.append(nil)
                return nil
            }
            let grade: AugmentGrade? = grades.indices.contains(index) ? grades[index] : nil
            card.grade = grade
            card.verdict = grade.map { OverlayContent.verdict($0, champion: shownChampion?.name) }
            ratings.append(grade.map { AugmentRating(grade: $0, order: 10 - $0.rank) })
            return card
        }
        if let best = OverlayContent.best(of: ratings) {
            slots[best]?.best = true
        }
        return OverlayContent(
            frame: frame, windowLayer: 0, slots: slots,
            champion: shownChampion,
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
        /// False draws letter placeholders instead of downloaded icons and writes at 1x: safe for a public repo.
        var art = true
    }

    static func run(_ request: Request, store: ContentStore, log: DiagnosticsLog) async -> Never {
        let image: NSBitmapImageRep?
        if let fixture = OverlayFixture.make(request.view, store: store) {
            image = await overlay(fixture, size: request.size ?? Stage.defaultSize, art: request.art, store: store, log: log)
        } else if let fixture = LobbyFixture.make(request.view, store: store) {
            image = await lobby(fixture, size: request.size ?? Stage.defaultSize, art: request.art, store: store)
        } else {
            image = await main(request, store: store, log: log)
        }
        guard let image else { finish(1, "Mayhem: the view did not render; no screenshot written.") }
        // Full-window mock scenes are large as PNGs; the small main window stays sharp.
        let isMain: Bool = [.mainPlay, .mainChampions, .mainSetup].contains(request.view)
        let shrink: Bool = !request.art && !isMain
        write(shrink ? (downscaled(image) ?? image) : image, to: request.path)
    }

    private static func overlay(_ fixture: OverlayFixture, size: CGSize, art: Bool, store: ContentStore, log: DiagnosticsLog) async -> NSBitmapImageRep? {
        let icons = fixture.offline || !art ? IconCache(store: nil) : IconCache.standard(for: store)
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

    private static func lobby(_ fixture: LobbyFixture, size: CGSize, art: Bool, store: ContentStore) async -> NSBitmapImageRep? {
        let icons = art ? IconCache.standard(for: store) : IconCache(store: nil)
        // With art: only labels the app really fetched, so without a cache every row is Unranked.
        // Without art the picture is for a public page and carries made-up tiers instead of published ones.
        let ids = fixture.team + fixture.bench
        let tiers: TierSource = fixture.ranked ? AppTiers.cached(store: store) : NoTiers()
        let content = fixture.ranked && !art
            ? LobbyContent.sample(championIDs: ids, current: fixture.team.first, store: store)
            : LobbyContent.make(championIDs: ids, current: fixture.team.first, store: store, tiers: tiers)
        await icons.settle(content.rows.map { .champion($0.id) })
        func names(_ ids: [String]) -> [String] { ids.compactMap { id in store.champions.first { $0.id == id }?.name } }
        let mock = MockLobby.render(.lobby(team: names(fixture.team), bench: names(fixture.bench)), size: size, scale: 2, backdrop: .calm)
        let window = CGRect(origin: .zero, size: size)
        let place = LobbyLayout.make(window: window, screen: window, rows: content.rows.count, more: content.more > 0, roles: content.roleHeight)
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
        let icons = request.art ? IconCache.standard(for: store) : IconCache(store: nil)
        let model = AppModel(store: store, log: log, icons: icons, offscreen: true)
        model.permissionOverride = .granted
        let overlay = OverlayController(model: model, offscreen: true)
        let checker = ReadinessChecker(model: model, overlay: overlay)
        let tiers = AppTiers.cached(store: store)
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

    /// The same picture at one pixel per point, which keeps a committed PNG small.
    static func downscaled(_ image: NSBitmapImageRep) -> NSBitmapImageRep? {
        let width = Int(image.size.width)
        let height = Int(image.size.height)
        guard image.pixelsWide > width, let canvas = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: canvas) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        image.draw(in: CGRect(x: 0, y: 0, width: width, height: height), from: .zero, operation: .copy, fraction: 1, respectFlipped: false, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
        return canvas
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
