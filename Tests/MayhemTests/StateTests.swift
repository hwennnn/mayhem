import AppKit
import CoreGraphics
import XCTest
@testable import Mayhem
@testable import MayhemCore

final class StateTests: XCTestCase {
    private var store: ContentStore!
    private let frame = CGRect(x: 0, y: 0, width: 1280, height: 720)
    private let ahri = GameSnapshot(gameMode: "KIWI", gameTime: 10, championName: "Ahri", rawChampionName: "", level: 3, items: [])
    private let ids = ["ARAM_JeweledGauntlet", "ARAM_Eureka", "ARAM_MysticPunch"]

    override func setUpWithError() throws {
        store = try ContentStore.bundled()
    }

    private func card(_ id: String, at centre: CGFloat) -> ReadCard {
        ReadCard(augmentID: id, box: CGRect(x: centre - 0.07, y: 0.4, width: 0.14, height: 0.04))
    }

    private func picker(_ cards: [ReadCard], snapshot: GameSnapshot? = nil) -> AppState {
        let snapshot = snapshot ?? ahri
        var state = AppState()
        state.phase = .picker
        state.snapshot = snapshot
        state.offer = SessionTracker.Offer(cards: cards, unreadSlots: SessionTracker.slots - cards.count)
        state.notes = NoteEngine(store: store).notes(champion: snapshot.championName, augmentIDs: cards.map(\.augmentID))
        state.windowFrame = frame
        state.gameFront = true
        return state
    }

    private var threeCards: [ReadCard] {
        [card(ids[0], at: 0.285), card(ids[1], at: 0.5), card(ids[2], at: 0.715)]
    }

    private func content(_ state: AppState) -> OverlayContent? {
        OverlayContent.make(state: state, store: store)
    }

    func testStatusLines() {
        var state = AppState()
        XCTAssertEqual(StatusLine.text(for: state), "No game")
        state.phase = .loading
        XCTAssertEqual(StatusLine.text(for: state), "Loading")
        state.phase = .inGame
        state.snapshot = ahri
        XCTAssertEqual(StatusLine.text(for: state), "In game: Ahri level 3, mode KIWI")
        XCTAssertEqual(StatusLine.text(for: picker(threeCards)), "Picker read: Jeweled Gauntlet, Eureka, Mystic Punch")
        state.simulation = true
        XCTAssertEqual(StatusLine.text(for: state), "Simulation. In game: Ahri level 3, mode KIWI")
    }

    func testOverlayShowsOneNotePerSlotInScreenOrder() throws {
        let shown = try XCTUnwrap(content(picker(threeCards)))
        XCTAssertEqual(shown.slots.map { $0?.augmentID }, ids)
        XCTAssertEqual(shown.slots.map { $0?.title }, ["Jeweled Gauntlet", "Eureka", "Mystic Punch"])
        XCTAssertEqual(shown.unreadSlots, 0)
        XCTAssertEqual(shown.champion?.name, "Ahri")
        XCTAssertEqual(shown.champion?.id, "Ahri")
        XCTAssertEqual(shown.champion?.role, store.champion(named: "Ahri").flatMap(ChampionRole.text))
        XCTAssertNotNil(shown.champion?.role)
        XCTAssertEqual(shown.frame, frame)
        XCTAssertFalse(shown.simulation)
    }

    func testScoresFollowSlotsAndMissingEvidenceStaysUnavailable() throws {
        var state = picker(threeCards)
        let fit = FitEngine(store: store)
        state.scores = fit.scores(champion: "Ahri", candidates: Array(ids.prefix(2)),
                                  grades: [ids[0]: .init(grade: .c, order: 80)],
                                  overall: [ids[0]: .init(grade: .s, order: 1), ids[1]: .init(grade: .s, order: 2)])
        let cards = try XCTUnwrap(content(state)).slots
        XCTAssertEqual(cards.map { $0?.score?.baseline }, [-1, 1, nil])
    }

    func testOverlayIsHiddenUnlessThePickerIsInFront() {
        var state = picker(threeCards)
        XCTAssertNotNil(content(state))
        state.gameFront = false
        XCTAssertNil(content(state), "another app is in front")
        state.gameFront = true
        state.overlayHidden = true
        XCTAssertNil(content(state), "hidden from the menu")
        state.overlayHidden = false
        state.windowFrame = nil
        XCTAssertNil(content(state), "no window to sit on")
        state.windowFrame = frame
        state.phase = .inGame
        XCTAssertNil(content(state), "no picker")
    }

    /// Asked for after the first real games: what to buy is on screen for the whole game, not only during a pick.
    func testBuildsAreShownForTheWholeGame() throws {
        func builds(_ state: AppState) -> BuildContent? { BuildContent.make(state: state, store: store) }
        var state = AppState()
        state.phase = .inGame
        state.snapshot = GameSnapshot(gameMode: "KIWI", gameTime: 300, championName: "Ahri", rawChampionName: "", level: 6, items: ["Infinity Edge"])
        state.windowFrame = frame
        state.gameFront = true
        XCTAssertNil(content(state), "no pick: no badges")
        let written = try XCTUnwrap(builds(state))
        XCTAssertEqual(written.champion.name, "Ahri")
        XCTAssertEqual(written.gameFrame, frame)
        XCTAssertFalse(written.builds.isEmpty, "the written build notes until the champion's data is in")

        state.itemPaths = [
            ItemPath(name: "Burst", core: ["Luden's Echo", "Stormsurge"], options: ["Rabadon's Deathcap"]),
            ItemPath(name: "Crit", core: ["Infinity Edge", "The Collector"], options: ["Lord Dominik's Regards"]),
        ]
        let shown = try XCTUnwrap(builds(state))
        XCTAssertEqual(shown.builds.map(\.name), ["Crit", "Burst"], "the path already bought into comes first")
        XCTAssertEqual(shown.builds[0].items.map(\.name), ["The Collector", "Lord Dominik's Regards"])

        var later = state
        later.snapshot = GameSnapshot(gameMode: "KIWI", gameTime: 312, championName: "Ahri", rawChampionName: "", level: 6, items: ["Infinity Edge"])
        XCTAssertEqual(builds(later), shown, "the clock alone redraws nothing")
        state.shopOpen = true
        XCTAssertEqual(builds(state), shown, "the same panel with the shop open")

        let offer = picker(threeCards)
        XCTAssertNotNil(builds(offer), "and during a pick")
        XCTAssertEqual(builds(offer)?.builds, content(offer)?.builds, "the same builds the pick would show")

        state.gameFront = false
        XCTAssertNil(builds(state))
        state.gameFront = true
        state.overlayHidden = true
        XCTAssertNil(builds(state))
        state.overlayHidden = false
        state.phase = .loading
        XCTAssertNil(builds(state))
        state.phase = .noGame
        state.snapshot = nil
        XCTAssertNil(builds(state))
    }

    func testOverlayDoesNotChangeWhenOnlyGameTimeMoves() {
        let later = GameSnapshot(gameMode: "KIWI", gameTime: 12, championName: "Ahri", rawChampionName: "", level: 3, items: [])
        XCTAssertEqual(content(picker(threeCards)), content(picker(threeCards, snapshot: later)))
    }

    func testOverlayDoesNotChangeWhenTheReaderBoxesJitter() {
        let jittered = [card(ids[0], at: 0.279), card(ids[1], at: 0.504), card(ids[2], at: 0.72)]
        XCTAssertEqual(content(picker(threeCards)), content(picker(jittered)))
    }

    func testUnreadCardLeavesItsSlotEmpty() throws {
        let shown = try XCTUnwrap(content(picker([threeCards[0], threeCards[2]])))
        XCTAssertEqual(shown.slots.map { $0?.augmentID }, [ids[0], nil, ids[2]])
        XCTAssertEqual(shown.unreadSlots, 1)
    }

    func testCardWithoutEffectShowsNoFitLines() throws {
        let bare = try XCTUnwrap(store.augments.first { $0.effect == nil })
        let shown = try XCTUnwrap(content(picker([card(bare.id, at: 0.26), threeCards[1]])))
        XCTAssertEqual(shown.slots[0]?.title, bare.name)
        XCTAssertTrue(shown.slots[0]?.spokenScore.contains("unavailable") == true)
    }

    func testUncertainAndMissingScoresAreDistinct() throws {
        var state = picker(threeCards)
        state.scores = FitEngine(store: store).scores(champion: "Ahri", candidates: [ids[1], ids[2]])
        let cards = try XCTUnwrap(content(state)).slots
        XCTAssertEqual(cards[0]?.spokenScore, "Jeweled Gauntlet, Fit unavailable")
        XCTAssertEqual(cards[1]?.spokenScore, "Eureka, Fit 6")
        XCTAssertEqual(cards[2]?.spokenScore, "Mystic Punch, Fit 5, limited evidence")
    }

    func testBuildsCarryItemsInPurchaseOrderWithTheirIDs() throws {
        let shown = try XCTUnwrap(content(picker(threeCards)))
        let profile = try XCTUnwrap(store.champion(named: "Ahri"))
        XCTAssertEqual(shown.builds.count, min(profile.builds.count, NoteEngine.maxBuilds))
        XCTAssertLessThanOrEqual(shown.builds.count, 3)
        for (build, source) in zip(shown.builds, profile.builds) {
            XCTAssertEqual(build.name, source.name)
            XCTAssertEqual(build.items.map(\.name), Array(source.items.prefix(BuildPath.shownItems)))
            XCTAssertFalse(build.reason.isEmpty)
            for item in build.items {
                XCTAssertEqual(item.id, store.itemID(named: item.name), item.name)
            }
        }
    }

    func testUnknownChampionShowsTheNameWithoutRoleOrBuilds() throws {
        let other = GameSnapshot(gameMode: "KIWI", gameTime: 1, championName: "Nobody", rawChampionName: "", level: 3, items: [])
        let shown = try XCTUnwrap(content(picker(threeCards, snapshot: other)))
        XCTAssertEqual(shown.champion, OverlayContent.Champion(id: nil, name: "Nobody", role: nil))
        XCTAssertEqual(shown.builds, [])
        XCTAssertEqual(shown.slots.compactMap { $0 }.count, 3)
    }

    func testSimulationIsMarked() throws {
        var state = picker(threeCards)
        state.simulation = true
        XCTAssertTrue(try XCTUnwrap(content(state)).simulation)
    }

    func testChampionIsFoundByWhicheverNameHasNotes() {
        let raw = GameSnapshot(gameMode: "KIWI", gameTime: 1, championName: "", rawChampionName: "game_character_displayname_Ahri", level: 1, items: [])
        XCTAssertEqual(store.championName(of: raw), "game_character_displayname_Ahri")
        XCTAssertEqual(store.championName(of: ahri), "Ahri")
        XCTAssertNil(store.championName(of: nil))
    }

    /// A client in another language sends its own word for the champion; the raw name still says who it is.
    func testLocalisedChampionNameStillGetsNotesAndBuilds() throws {
        let korean = GameSnapshot(
            gameMode: "KIWI", gameTime: 1, championName: "\u{C544}\u{B9AC}",
            rawChampionName: "game_character_displayname_Ahri", level: 3, items: []
        )
        var state = picker(threeCards, snapshot: korean)
        state.notes = NoteEngine(store: store).notes(champion: store.championName(of: korean), augmentIDs: ids)
        let shown = try XCTUnwrap(content(state))
        XCTAssertEqual(shown.champion?.id, "Ahri")
        XCTAssertFalse(shown.builds.isEmpty)
    }

    func testUnknownChampionKeepsTheNameTheGameShows() {
        let new = GameSnapshot(gameMode: "KIWI", gameTime: 1, championName: "Newcomer", rawChampionName: "game_character_displayname_Newcomer", level: 1, items: [])
        XCTAssertEqual(store.championName(of: new), "Newcomer")
        XCTAssertEqual(OverlayContent.champion(named: store.championName(of: new), store: store)?.name, "Newcomer")
    }

    func testNotesAreWorkedOutAgainWhenAnOwnedItemChanges() throws {
        let offer = SessionTracker.Offer(cards: threeCards, unreadSlots: 0)
        let builds = try XCTUnwrap(store.champion(named: "Ahri")?.builds)
        let build = try XCTUnwrap(builds.last)
        let others = Set(builds.dropLast().flatMap(\.items))
        let own = try XCTUnwrap(build.items.prefix(BuildPath.shownItems).first { !others.contains($0) })
        let bought = GameSnapshot(gameMode: "KIWI", gameTime: 20, championName: "Ahri", rawChampionName: "", level: 3, items: [own])
        let before = NoteInputs(offer: offer, champion: "Ahri", snapshot: ahri)
        XCTAssertEqual(before, NoteInputs(offer: offer, champion: "Ahri", snapshot: ahri))
        XCTAssertNotEqual(before, NoteInputs(offer: offer, champion: "Ahri", snapshot: bought))
        XCTAssertNotEqual(before, NoteInputs(offer: nil, champion: "Ahri", snapshot: ahri))
        XCTAssertNotEqual(before, NoteInputs(offer: offer, champion: "Garen", snapshot: ahri))

        let engine = NoteEngine(store: store)
        let old = engine.notes(champion: "Ahri", augmentIDs: ids, ownedItems: [])
        let new = engine.notes(champion: "Ahri", augmentIDs: ids, ownedItems: bought.items)
        XCTAssertEqual(new.builds.first?.name, build.name, "the build the player is on is listed first")
        XCTAssertNotEqual(old.builds.first?.reason, new.builds.first?.reason)
        XCTAssertEqual(old.cards, new.cards, "the three card notes do not depend on items")
    }
}

@MainActor
private final class FailingSource: GameSource {
    var needsPermission = false
    var isFront = true
    var attempts = 0
    var failure = FailureReason.captureFailed(-3811)
    let target = WindowPlace(frame: .zero, layer: 0, windowID: 1)

    func place() -> WindowPlace? { target }

    func capture(_ place: WindowPlace) async -> CaptureOutcome {
        attempts += 1
        return .failed(failure)
    }
}

extension StateTests {
    @MainActor
    func testInternalCaptureErrorRetriesOnceOnlyWhileEligible() async {
        let source = FailingSource()
        _ = await source.captureWithRetry(source.target) { true }
        XCTAssertEqual(source.attempts, 2)
        _ = await source.captureWithRetry(source.target) { false }
        XCTAssertEqual(source.attempts, 3)
        source.isFront = false
        _ = await source.captureWithRetry(source.target) { true }
        XCTAssertEqual(source.attempts, 4)
        source.isFront = true
        source.failure = .permissionMissing
        _ = await source.captureWithRetry(source.target) { true }
        XCTAssertEqual(source.attempts, 5)
    }

}

private actor ProviderProbe {
    private(set) var calls = 0
    func failSlowly() async throws -> (Data, URLResponse) {
        calls += 1
        try await Task.sleep(for: .milliseconds(300))
        throw URLError(.timedOut)
    }
}

extension StateTests {
    @MainActor
    func testLiveInventoryConfirmedPicksAndLateFailure() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let provider = ProviderProbe()
        let model = AppModel(store: store, log: DiagnosticsLog(), icons: IconCache(store: nil), offscreen: true)
        model.augmentTiers = AugmentTiers(patch: store.patch, augments: store.augments.map { ($0.id, $0.name) },
                                          directory: folder, loader: { _ in try await provider.failSlowly() })
        var tracker = SessionTracker(pickLevels: store.pickLevels)
        func poll(_ seconds: Int, item: Int? = nil) -> SessionTracker.Output {
            let inventory = item.map { #"[{"itemID":\#($0),"displayName":"localized"}]"# } ?? "[]"
            let json = #"{"activePlayer":{"level":7,"riotId":"Test#1"},"allPlayers":[{"riotId":"Test#1","championName":"Ahri","items":\#(inventory)}],"gameData":{"gameMode":"KIWI","gameTime":\#(seconds)}}"#
            let fetch = LiveFetch(state: LiveClient.parse(Data(json.utf8)), outcome: .ok)
            return tracker.apiResult(fetch, now: 0)
        }
        let first = poll(50)
        let generation = try XCTUnwrap(first.capture)
        // The test owns the capture, so only forward outputs without a capture request.
        model.apply(tracker.tick(now: 0))
        let reading = PickerReading(slots: threeCards.map(SlotReading.matched), exactTriple: true, headingVisible: true)
        model.apply(tracker.reading(reading, generation: generation, now: 0.01))
        let initial = try XCTUnwrap(model.state.scores["ARAM_Eureka"])
        XCTAssertEqual(initial.context, 0)
        model.apply(poll(51, item: 3089))
        XCTAssertEqual(model.state.scores["ARAM_Eureka"]?.context, 2)
        model.apply(poll(52, item: 999999))
        XCTAssertEqual(model.state.scores["ARAM_Eureka"], initial)
        XCTAssertTrue(model.state.confirmed.isEmpty)
        let session = model.pickSession
        let menu = StatusMenu(model: model, openWindow: {})
        let root = NSMenu()
        menu.menuNeedsUpdate(root)
        let choices = try XCTUnwrap(root.item(withTitle: "Confirmed picks (0)")?.submenu)
        XCTAssertNotNil(choices.item(withTitle: "Eureka"))
        let catalog = try XCTUnwrap(choices.item(withTitle: "All augments")?.submenu)
        let index = catalog.indexOfItem(withTitle: "Witchful Thinking")
        guard index >= 0 else { return XCTFail("missing confirmation item") }
        catalog.performActionForItem(at: index)
        XCTAssertEqual(model.state.scores["ARAM_Eureka"]?.context, 2)
        catalog.performActionForItem(at: index)
        XCTAssertEqual(model.state.scores["ARAM_Eureka"], initial)
        model.togglePick("ARAM_WitchfulThinking", session: session)
        model.apply(tracker.apiResult(LiveFetch(state: .noGame, outcome: .malformed), now: 0.1))
        model.apply(poll(50))
        XCTAssertEqual(model.state.confirmed, ["ARAM_WitchfulThinking"])
        let scores = model.state.scores
        try await Task.sleep(for: .milliseconds(450))
        let calls = await provider.calls
        XCTAssertEqual(calls, 1, "one match-start request and none for offers, inventory or pick edits")
        XCTAssertEqual(model.state.scores, scores)
        _ = poll(1)
        model.apply(tracker.tick(now: 0))
        model.togglePick("ARAM_WitchfulThinking", session: session)
        XCTAssertTrue(model.state.confirmed.isEmpty)
        XCTAssertTrue(model.state.scores.isEmpty)
        XCTAssertTrue(model.state.recent.isEmpty)
    }
}

extension StateTests {
    @MainActor
    func testLocalSpellTransitionThroughTrackerAndScoring() throws {
        enum Fixture: CaseIterable {
            case positive, wrongRow, duplicateSpell, sameIcon, ambiguousPlayer, staleClock, reroll, occlusion
            case changedPlayer, reconnect, rewind, override, alreadyOwned, mismatchedName
        }
        for fixture in Fixture.allCases {
            let model = AppModel(store: store, log: DiagnosticsLog(), icons: IconCache(store: nil), offscreen: true)
            var tracker = SessionTracker(pickLevels: store.pickLevels)
            func poll(_ time: Double, _ changed: Bool) throws {
                let data = FakeGame.payload(champion: "Ahri", level: 7, mode: "KIWI", gameTime: time,
                                            bladeWaltz: changed || fixture == .alreadyOwned)
                var root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                var local = try XCTUnwrap((root["allPlayers"] as? [[String: Any]])?.first)
                var spells = try XCTUnwrap(local["summonerSpells"] as? [String: [String: String]])
                var extras = [[String: Any]]()
                if changed {
                    switch fixture {
                    case .wrongRow:
                        var other = local
                        other["riotId"] = "Other#22"
                        other["summonerName"] = "Other#22"
                        extras.append(other)
                        spells.removeAll()
                    case .duplicateSpell: spells["summonerSpellOne"] = spells["summonerSpellTwo"]
                    case .sameIcon:
                        spells["summonerSpellTwo"] = ["displayName": "Heal", "rawDisplayName": "GeneratedTip_SummonerSpell_SummonerHeal_DisplayName"]
                        for key in spells.keys { spells[key]?["icon"] = "identical" }
                    case .ambiguousPlayer: extras.append(local)
                    case .changedPlayer:
                        local["riotId"] = "Different#1"
                        root["activePlayer"] = ["level": 7, "riotId": "Different#1"]
                    case .mismatchedName: spells["summonerSpellTwo"]?["displayName"] = "Blade Waltz II"
                    default: break
                    }
                }
                local["summonerSpells"] = spells
                root["allPlayers"] = [local] + extras
                let parsed = LiveClient.parse(try JSONSerialization.data(withJSONObject: root))
                _ = tracker.apiResult(LiveFetch(state: parsed, outcome: .ok), now: 0)
                model.apply(tracker.tick(now: 0))
            }
            func read(_ first: String?) throws {
                let generation = try XCTUnwrap(tracker.manualRead(now: 0).capture)
                var cards = threeCards
                if let first { cards[0] = card(first, at: 0.285) }
                let reading = PickerReading(slots: cards.map(SlotReading.matched), exactTriple: true, headingVisible: true)
                model.apply(tracker.reading(first == nil ? nil : reading, generation: generation, now: 0))
            }
            try poll(50, false)
            try read(PickDetection.id)
            if fixture == .reroll { try read("ARAM_Recursion"); try read("ARAM_Recursion") }
            if fixture == .override {
                model.togglePick(PickDetection.id, session: model.pickSession)
                model.togglePick(PickDetection.id, session: model.pickSession)
            }
            try read(nil)
            if fixture == .occlusion { try read(PickDetection.id) }
            try read(nil)
            XCTAssertTrue(model.state.confirmed.isEmpty)
            try poll(fixture == .rewind ? 1 : 52, true)
            model.apply(tracker.tick(now: 0))
            XCTAssertTrue(model.state.confirmed.isEmpty)
            if fixture == .reconnect {
                model.apply(tracker.apiResult(LiveFetch(state: .noGame, outcome: .timeout), now: 11))
            }
            try poll(fixture == .staleClock ? 52 : 54, true)
            let detected = fixture == .positive
            XCTAssertEqual(model.state.confirmed.contains(PickDetection.id), detected, "\(fixture)")
            try read("ARAM_HeavyHitter")
            try read("ARAM_HeavyHitter")
            if fixture == .ambiguousPlayer {
                XCTAssertTrue(model.state.scores.isEmpty)
            } else {
                XCTAssertEqual(model.state.scores["ARAM_HeavyHitter"]?.context, detected ? 2 : 0, "\(fixture)")
            }
            if detected {
                model.apply(tracker.apiResult(LiveFetch(state: .noGame, outcome: .timeout), now: 0.1))
                try poll(56, true)
                XCTAssertTrue(model.state.confirmed.contains(PickDetection.id))
                model.togglePick(PickDetection.id, session: model.pickSession)
                try poll(58, true)
                XCTAssertTrue(model.state.confirmed.isEmpty)
                XCTAssertEqual(model.state.scores["ARAM_HeavyHitter"]?.context, 0)
            }
        }
    }
}
