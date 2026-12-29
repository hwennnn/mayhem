import AppKit
import Combine
import MayhemCore

/// Where the app gets its two inputs: the Live Client answer and frames of the game window.
struct Feed {
    var poll: @Sendable () async -> LiveFetch
    var source: GameSource
    var simulation: Bool

    @MainActor
    static func live() -> Feed {
        Feed(poll: { await LiveClient.fetchDetailed() }, source: LiveGameSource(), simulation: false)
    }

    /// The stage with a canned "in game" answer; no network at all.
    @MainActor
    static func demo(stage: Stage) -> Feed {
        Feed(
            poll: { LiveFetch(state: .inGame(Stage.demoSnapshot), outcome: .ok) },
            source: StageSource(stage: stage, realCapture: false),
            simulation: true
        )
    }
}

/// Counters and test hooks. The rehearsal reads the counters and uses the hooks; nothing else does.
struct LoopProbe {
    var captures = 0
    var applied = 0
    var discarded = 0
    var readTimes: [Int] = []
    var captureStarts: [TimeInterval] = []
    /// Seconds to hold a finished reading before it reaches the tracker.
    var holdReading: (@MainActor (_ generation: Int) -> TimeInterval)?
    /// Called once a frame has been taken, before it is read.
    var onCaptured: (@MainActor (_ generation: Int) -> Void)?
    /// Called after a reading reached the tracker, with the time its capture started.
    var onApplied: (@MainActor (_ captureStartedAt: TimeInterval) -> Void)?
}

/// The one owner of app state. It feeds Core's `SessionTracker` and applies what the tracker decides;
/// the menu, the windows and the overlay only read `state`.
@MainActor
final class AppModel: ObservableObject {
    static let idlePoll: TimeInterval = 5
    static let gamePoll: TimeInterval = 2

    @Published private(set) var state = AppState()

    let store: ContentStore
    let log: DiagnosticsLog
    let icons: IconCache
    /// Where augment letters come from. Nil keeps the app offline: headless runs, tests and the rehearsal.
    var augmentTiers: AugmentTiers?
    /// Looks in a row that did not show the shop.
    private var shopMisses = 0
    var probe = LoopProbe()
    /// Makes the app behave as if Screen Recording were not granted, to check that path.
    var permissionOverride: ScreenPermission? {
        didSet { refreshPermission() }
    }

    private let matcher: NameMatcher
    private let engine: NoteEngine
    private let offscreen: Bool
    private let liveFeed: Feed
    private var feed: Feed
    private var feedID = 0
    private var tracker: SessionTracker
    private var stage: Stage?

    private var loop: Task<Void, Never>?
    private var nap: Task<Void, Never>?
    private var woken = false
    private var pollInFlight = false
    private var nextPoll: TimeInterval = 0
    private var probeDelay: TimeInterval?
    private var observers: [NSObjectProtocol] = []
    private var reportedPermission: ScreenPermission?
    private var reportedLeague: DiagnosticEvent?
    private var tracedGame: [String: AnyHashable]?
    private let trace = FieldTrace.shared

    /// `offscreen` keeps the demo stage off the screen; the screenshot flag and self-test use that.
    init(store: ContentStore, log: DiagnosticsLog, icons: IconCache, feed: Feed? = nil, offscreen: Bool = false) {
        self.store = store
        self.log = log
        self.icons = icons
        self.offscreen = offscreen
        matcher = NameMatcher(augments: store.augments)
        engine = NoteEngine(store: store)
        tracker = SessionTracker(pickLevels: store.pickLevels)
        liveFeed = feed ?? .live()
        self.feed = liveFeed
        state.simulation = liveFeed.simulation
        refreshPermission()
    }

    func start() {
        guard loop == nil else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.surroundingsChanged() }
            })
        }
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.surroundingsChanged() }
        })
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.step()
            }
        }
    }

    // MARK: Actions

    func toggleOverlay() {
        update { $0.overlayHidden.toggle() }
    }

    func readNow() {
        apply(tracker.manualRead(now: now))
        wake()
    }

    var demoStage: Stage? { stage }

    /// What the demo picker is drawn over, to check the notes on light and dark scenes.
    var demoBackdrop = Stage.Backdrop.calm {
        didSet { stage?.backdrop = demoBackdrop }
    }

    func setDemo(_ on: Bool) {
        guard on != (stage != nil) else { return }
        stage?.close()
        stage = on ? Stage(offscreen: offscreen, backdrop: demoBackdrop) : nil
        feed = stage.map(Feed.demo) ?? liveFeed
        feedID += 1
        tracker = SessionTracker(pickLevels: store.pickLevels)
        pollInFlight = false
        nextPoll = 0
        probeDelay = nil
        var fresh = AppState()
        fresh.permission = state.permission
        fresh.overlayHidden = state.overlayHidden
        fresh.simulation = feed.simulation
        state = fresh
        wake()
    }

    func refreshPermission() {
        let permission = permissionOverride ?? ScreenCapture.permission
        if reportedPermission != permission {
            reportedPermission = permission
            log.record(.permission(permission.diagnostic))
        }
        update { $0.permission = permission }
    }

    func requestPermission() {
        ScreenCapture.requestPermission()
    }

    func copyDiagnostics() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(log.report(), forType: .string)
    }

    /// The game came forward or went away, changed space, or the screens changed.
    func surroundingsChanged() {
        guard state.snapshot != nil else { return }
        let wasFront = state.gameFront
        let place = locate()
        if place != nil, !wasFront {
            apply(tracker.manualRead(now: now))
        }
        wake()
    }

    // MARK: Loop

    private func step() async {
        if !pollInFlight, now >= nextPoll {
            startPoll()
        }
        apply(tracker.tick(now: now))
        let untilPoll = pollInFlight ? TimeInterval.infinity : nextPoll - now
        let wait = min(untilPoll, probeDelay ?? .infinity, 3600)
        await sleep(for: max(wait, 0.02), tolerance: state.phase == .noGame ? 1 : 0.05)
    }

    private func startPoll() {
        pollInFlight = true
        let id = feedID
        let poll = feed.poll
        Task {
            let fetch = await poll()
            guard id == feedID else { return }
            pollInFlight = false
            recordLeague()
            traceGame(fetch)
            update { $0.api = fetch.outcome }
            apply(tracker.apiResult(fetch, now: now))
            nextPoll = now + (state.phase == .noGame ? Self.idlePoll : Self.gamePoll)
            if state.phase != .noGame {
                refreshPermission()
            }
            wake()
        }
    }

    /// Records what the tracker decided, starts the capture it asked for, and publishes the new state.
    private func apply(_ output: SessionTracker.Output) {
        log.record(output.events)
        recordCards(from: state.offer, to: output.offer)
        probe.discarded += output.events.filter { if case .readingDiscarded = $0 { return true } else { return false } }.count
        probeDelay = output.nextProbeDelay

        var notes = state.notes
        let champion = store.championName(of: output.snapshot)
        let before = NoteInputs(offer: state.offer, champion: store.championName(of: state.snapshot), snapshot: state.snapshot)
        let inputs = NoteInputs(offer: output.offer, champion: champion, snapshot: output.snapshot)
        if inputs != before {
            notes = output.offer.map {
                engine.notes(champion: champion, augmentIDs: $0.augmentIDs, ownedItems: inputs.items)
            }
        }
        if champion != before.champion {
            preloadIcons(for: champion)
            loadGrades(for: champion)
        }
        update {
            if champion != before.champion {
                $0.grades = self.cachedGrades(for: champion)
                $0.gradesPending = self.augmentTiers != nil && champion.flatMap(self.store.champion(named:))?.key != nil && $0.grades.isEmpty
                $0.itemPaths = self.cachedPaths(for: champion)
                $0.overallGrades = self.augmentTiers?.overallGrades() ?? [:]
            }
            $0.phase = output.phase
            $0.snapshot = output.snapshot
            $0.offer = output.offer
            $0.notes = notes
            if output.snapshot == nil {
                $0.windowFrame = nil
                $0.gameFront = false
            }
        }
        if let generation = output.capture {
            startCapture(generation)
        }
    }

    private func cachedGrades(for champion: String?) -> [String: AugmentRating] {
        guard let key = champion.flatMap(store.champion(named:))?.key else { return [:] }
        return augmentTiers?.grades(championKey: key) ?? [:]
    }

    private func cachedPaths(for champion: String?) -> [ItemPath] {
        guard let key = champion.flatMap(store.champion(named:))?.key else { return [] }
        return augmentTiers?.itemPaths(championKey: key) ?? []
    }

    /// Fetches the champion's augment letters when a game starts; they are on disk for the rest of the patch.
    private func loadGrades(for champion: String?) {
        guard let tiers = augmentTiers, let key = champion.flatMap(store.champion(named:))?.key else { return }
        let id = feedID
        Task {
            await tiers.refresh(championKey: key) { [weak self] overall in
                await self?.publishOverall(overall, champion: champion, feedID: id)
            }
            guard id == feedID, store.championName(of: state.snapshot) == champion else { return }
            update {
                $0.gradesPending = false
                $0.grades = tiers.grades(championKey: key)
                $0.itemPaths = tiers.itemPaths(championKey: key)
                $0.overallGrades = tiers.overallGrades()
            }
        }
    }

    private func publishOverall(_ overall: [String: AugmentRating], champion: String?, feedID id: Int) {
        guard id == feedID, store.championName(of: state.snapshot) == champion else { return }
        update { $0.overallGrades = overall }
    }

    /// Fetches the champion's portrait and build item icons when a game starts, so they are ready for the first offer.
    private func preloadIcons(for champion: String?) {
        guard let profile = champion.flatMap(store.champion(named:)) else { return }
        let items = profile.builds.flatMap(\.items).compactMap(store.itemID(named:)).map(IconCache.Key.item)
        icons.preload([.champion(profile.id)] + items)
    }

    /// Re-reads where the game window is and whether the game is in front. Nil when nothing may be read or shown.
    @discardableResult
    private func locate() -> WindowPlace? {
        let place = feed.source.isFront ? feed.source.place() : nil
        update {
            $0.gameFront = place != nil
            if let place {
                $0.windowFrame = place.frame
                $0.windowLayer = place.layer
            }
        }
        return place
    }

    private func startCapture(_ generation: Int) {
        let id = feedID
        let source = feed.source
        let startedAt = now
        probe.captures += 1
        probe.captureStarts.append(startedAt)

        guard source.isFront else {
            // Not in front: nothing is captured, and the tracker hears "no cards".
            locate()
            finish(tracker.reading(nil, generation: generation, now: now), startedAt)
            return
        }
        guard let place = locate() else {
            finish(tracker.captureFailed(.noWindow, generation: generation, now: now), startedAt)
            return
        }
        if source.needsPermission || permissionOverride != nil {
            refreshPermission()
            guard state.permission == .granted else {
                finish(tracker.captureFailed(.permissionMissing, generation: generation, now: now), startedAt)
                return
            }
        }

        Task {
            let outcome = await source.captureWithRetry(place) {
                id == self.feedID && self.state.snapshot != nil && self.permissionOverride != .missing
            }
            guard id == feedID else { return }
            switch outcome {
            case .failed(let reason):
                finish(tracker.captureFailed(reason, generation: generation, now: now), startedAt)
            case .frame(let frame):
                let info = frame.info
                log.record(.capture(
                    windowWidth: Int(info.windowSize.width), windowHeight: Int(info.windowSize.height),
                    pixelWidth: info.pixelWidth, pixelHeight: info.pixelHeight, scale: info.scale,
                    onScreen: true, frontmost: true
                ))
                probe.onCaptured?(generation)
                let trace = self.trace
                let detailed = await CardReader.readDetailed(frame.image, matcher: matcher, trace: trace.map { trace in
                    { seen in
                        var fields = FieldTrace.fields(seen)
                        fields["window"] = [Int(info.windowSize.width), Int(info.windowSize.height)]
                        fields["pixels"] = [info.pixelWidth, info.pixelHeight]
                        fields["generation"] = generation
                        trace.write("read", fields)
                    }
                })
                let stats = detailed.stats
                log.record(.ocr(
                    durationMs: stats.durationMs, lines: stats.lineCount, slots: stats.matchedSlots,
                    lowest: ConfidenceBucket(similarity: stats.lowestSimilarity),
                    heading: stats.headingVisible, unreadable: stats.unreadableSlots
                ))
                probe.readTimes.append(stats.durationMs)
                if let hold = probe.holdReading?(generation), hold > 0 {
                    try? await Task.sleep(for: .seconds(hold))
                }
                guard id == feedID else { return }
                let output = tracker.reading(detailed.reading, generation: generation, now: now)
                if output.events.contains(where: { if case .readingDiscarded = $0 { return true }; return false }) {
                    finish(output, startedAt)
                    return
                }
                shopMisses = stats.shopOpen ? 0 : shopMisses + 1
                let shopOpen: Bool = stats.shopOpen || (state.shopOpen && shopMisses < 2)
                update {
                    $0.lastCapture = info
                    $0.lastRead = stats
                    $0.shopOpen = shopOpen
                }
                finish(output, startedAt)
            }
        }
    }

    /// Which League processes are running, written to the log when it changes. Not in demo or rehearsal.
    private func recordLeague() {
        guard !feed.simulation else { return }
        let running = GameApp.running()
        let event = DiagnosticEvent.league(game: running.game != nil, client: running.clientOpen)
        if event != reportedLeague {
            reportedLeague = event
            log.record(event)
        }
    }

    /// Which of the three columns hold a card, and which changed, each time the offer changes.
    private func recordCards(from before: SessionTracker.Offer?, to after: SessionTracker.Offer?) {
        guard before != after else { return }
        let count = max(before?.slotCount ?? 0, after?.slotCount ?? 0, SessionTracker.slots)
        func ids(_ offer: SessionTracker.Offer?) -> [String?] {
            (0..<count).map { slot in offer?.cards.first { $0.slot == slot }?.augmentID }
        }
        let old = ids(before)
        let new = ids(after)
        guard old != new else { return }
        log.record(.cards(shown: new.map { $0 != nil }, changed: zip(old, new).map { $0 != $1 }))
        trace?.write("offer", ["cards": new.map { $0 ?? "" }])
    }

    /// The field trace's view of the game: the mode's own name, the champion, level and items, when they change.
    private func traceGame(_ fetch: LiveFetch) {
        guard let trace, !feed.simulation else { return }
        var fields: [String: AnyHashable] = ["phase": "noGame"]
        switch fetch.state {
        case .noGame: break
        case .loading: fields["phase"] = "loading"
        case let .inGame(snapshot):
            fields = [
                "phase": "inGame", "gameMode": snapshot.gameMode, "champion": snapshot.championName,
                "rawChampion": snapshot.rawChampionName, "level": snapshot.level, "items": snapshot.items,
            ]
        }
        guard fields != tracedGame else { return }
        tracedGame = fields
        var object: [String: Any] = fields
        if case let .inGame(snapshot) = fetch.state { object["gameTime"] = snapshot.gameTime }
        trace.write("game", object)
    }

    private func finish(_ output: SessionTracker.Output, _ captureStartedAt: TimeInterval) {
        probe.applied += 1
        let previous = state.offer?.augmentIDs
        apply(output)
        if let ids = state.offer?.augmentIDs, ids != previous, state.gameFront, !state.overlayHidden {
            let own = ids.filter { state.grades[$0] != nil }.count
            let overall = ids.filter { state.grades[$0] == nil && state.overallGrades[$0] != nil }.count
            log.record(.suggestion(elapsedMs: Int((now - captureStartedAt) * 1000),
                                   champion: own, overall: overall, missing: ids.count - own - overall))
        }
        probe.onApplied?(captureStartedAt)
        wake()
    }

    var now: TimeInterval {
        ProcessInfo.processInfo.systemUptime
    }

    private func update(_ change: (inout AppState) -> Void) {
        var next = state
        change(&next)
        if next != state {
            state = next
        }
    }

    private func sleep(for seconds: TimeInterval, tolerance: TimeInterval) async {
        if !woken {
            let task = Task<Void, Never> {
                try? await Task.sleep(for: .seconds(seconds), tolerance: .seconds(tolerance))
            }
            nap = task
            await task.value
            nap = nil
        }
        woken = false
    }

    /// Ends the current sleep, or skips the next one when the loop is busy.
    private func wake() {
        woken = true
        nap?.cancel()
    }
}
