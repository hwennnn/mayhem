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

    func testChampionGradeOverridesOverallAndMissingCardsStayUnrated() throws {
        var state = picker(threeCards)
        state.overallGrades = [ids[0]: AugmentRating(grade: .s, order: 1),
                               ids[1]: AugmentRating(grade: .a, order: 2)]
        state.grades = [ids[0]: AugmentRating(grade: .c, order: 80)]
        let cards = try XCTUnwrap(content(state)).slots
        XCTAssertEqual(cards.map { $0?.grade }, [.c, .a, nil])
        XCTAssertTrue(cards[1]?.verdict?.hasSuffix(" overall") == true)
        XCTAssertNil(cards[2]?.verdict)
        XCTAssertFalse(cards[2]?.best == true)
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

    /// Asked for after the first real games: what to buy, shown when the shop is opened.
    func testOpenShopShowsWhatToBuyNextAndNothingElse() throws {
        var state = AppState()
        state.phase = .inGame
        state.snapshot = GameSnapshot(gameMode: "KIWI", gameTime: 300, championName: "Ahri", rawChampionName: "", level: 6, items: ["Infinity Edge"])
        state.windowFrame = frame
        state.gameFront = true
        XCTAssertNil(content(state), "no shop, no pick: nothing is shown")

        state.shopOpen = true
        let written = try XCTUnwrap(content(state))
        XCTAssertTrue(written.shop)
        XCTAssertTrue(written.slots.isEmpty, "no badges in the shop")
        XCTAssertFalse(written.builds.isEmpty, "the written build notes until the champion's data is in")

        state.itemPaths = [
            ItemPath(name: "Burst", core: ["Luden's Echo", "Stormsurge"], options: ["Rabadon's Deathcap"]),
            ItemPath(name: "Crit", core: ["Infinity Edge", "The Collector"], options: ["Lord Dominik's Regards"]),
        ]
        let shown = try XCTUnwrap(content(state))
        XCTAssertEqual(shown.builds.map(\.name), ["Crit", "Burst"], "the path already bought into comes first")
        XCTAssertEqual(shown.builds[0].items.map(\.name), ["The Collector", "Lord Dominik's Regards"])

        state.gameFront = false
        XCTAssertNil(content(state))
        state.gameFront = true
        state.overlayHidden = true
        XCTAssertNil(content(state))
        state.overlayHidden = false
        state.shopOpen = false
        XCTAssertNil(content(state))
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
        XCTAssertNil(shown.slots[0]?.effect)
        XCTAssertNil(shown.slots[0]?.fit)
        XCTAssertNil(shown.slots[0]?.fitLabel)
    }

    func testEveryCardHasTheSameStructureAndAPlainFitLabel() throws {
        let shown = try XCTUnwrap(content(picker(threeCards)))
        for card in shown.slots.compactMap({ $0 }) {
            XCTAssertNotNil(card.effect, card.title)
            if let label = card.fitLabel {
                XCTAssertTrue(["Synergy", "Tradeoff", "Conflict"].contains(label), label)
                XCTAssertNotNil(card.fit)
            } else {
                XCTAssertNil(card.fit)
            }
        }
        XCTAssertEqual([NoteKind.synergy, .tradeoff, .conflict].map(OverlayContent.label), ["Synergy", "Tradeoff", "Conflict"])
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

    func testUnknownSlotAndCrossPopulationTieCannotDeclareWinner() throws {
        var state = picker(threeCards)
        state.grades = [ids[0]: .init(grade: .a, order: 10), ids[1]: .init(grade: .b, order: 20)]
        XCTAssertFalse(try XCTUnwrap(content(state)).slots.contains { $0?.best == true })
        state.overallGrades = [ids[2]: .init(grade: .a, order: 1)]
        let mixed = try XCTUnwrap(content(state))
        XCTAssertFalse(mixed.slots.contains { $0?.best == true })
        XCTAssertEqual(mixed.slots[2]?.grade, .a)
        state.grades[ids[2]] = .init(grade: .a, order: 15)
        XCTAssertTrue(try XCTUnwrap(content(state)).slots[0]?.best == true)
        state.offer = SessionTracker.Offer(cards: Array(threeCards.prefix(2)), unreadSlots: 1)
        XCTAssertFalse(try XCTUnwrap(content(state)).slots.contains { $0?.best == true })
    }

    func testProvisionalOverallLettersStayVisibleWithoutAnEarlyWinner() throws {
        var state = picker(threeCards)
        state.overallGrades = [ids[0]: .init(grade: .a, order: 1), ids[1]: .init(grade: .b, order: 2),
                               ids[2]: .init(grade: .c, order: 3)]
        state.gradesPending = true
        let provisional = try XCTUnwrap(content(state))
        XCTAssertEqual(provisional.slots.map { $0?.grade }, [.a, .b, .c])
        XCTAssertFalse(provisional.slots.contains { $0?.best == true })
        state.gradesPending = false
        XCTAssertTrue(try XCTUnwrap(content(state)).slots[0]?.best == true)
        state.grades = [ids[1]: .init(grade: .s, order: 1)]
        XCTAssertTrue(try XCTUnwrap(content(state)).slots[1]?.best == true)
        state.snapshot = nil
        XCTAssertFalse(try XCTUnwrap(content(state)).slots.contains { $0?.best == true })
    }
}
