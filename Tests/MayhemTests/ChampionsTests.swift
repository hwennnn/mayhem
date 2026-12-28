import AppKit
import XCTest
@testable import Mayhem
@testable import MayhemCore

final class ChampionsTests: XCTestCase {
    private var store: ContentStore!

    override func setUpWithError() throws {
        store = try ContentStore.bundled()
    }

    func testTierBadgeShowsTheSourceLabelUnchanged() {
        XCTAssertEqual(TierLabel.allCases.map(TierBadge.text), ["OP", "T1", "T2", "T3", "T4", "T5", "Unranked"])
        XCTAssertEqual(TierBadge.emphasis(.op), .strong)
        XCTAssertEqual(TierBadge.emphasis(.t1), .strong)
        XCTAssertEqual(TierBadge.emphasis(.t3), .normal)
        XCTAssertEqual(TierBadge.emphasis(.t5), .quiet)
        XCTAssertEqual(TierBadge.emphasis(.unranked), .quiet)
    }

    func testWithoutTiersEveryChampionIsUnranked() {
        let rows = ChampionRow.all(store: store, tiers: NoTiers())
        XCTAssertEqual(rows.count, store.champions.count)
        XCTAssertTrue(rows.allSatisfy { $0.tier == .unranked })
        XCTAssertNil(NoTiers().patch)
        XCTAssertEqual(rows.map(\.name), rows.map(\.name).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })
    }

    func testRowsCarryRoleAndBuildsWhereTheChampionHasAProfile() throws {
        let rows = ChampionRow.all(store: store, tiers: SampleTiers(store: store))
        let ahri = try XCTUnwrap(rows.first { $0.name == "Ahri" })
        XCTAssertEqual(ahri.role, "Ranged magic burst")
        XCTAssertFalse(ahri.builds.isEmpty)
        XCTAssertLessThanOrEqual(ahri.builds.count, NoteEngine.maxBuilds)
        for row in rows {
            if let role = row.role {
                XCTAssertTrue((2...4).contains(role.split(separator: " ").count), "\(row.name): \(role)")
            }
        }
        let bare = try XCTUnwrap(store.champions.first { !$0.hasProfile })
        let row = try XCTUnwrap(rows.first { $0.id == bare.id })
        XCTAssertNil(row.role)
        XCTAssertEqual(row.builds, [])
    }

    func testSearchIgnoresCaseSpacesAndPunctuation() {
        let rows = ChampionRow.all(store: store, tiers: NoTiers())
        XCTAssertEqual(ChampionRow.filter(rows, search: "").count, rows.count)
        XCTAssertEqual(ChampionRow.filter(rows, search: "  ").count, rows.count)
        XCTAssertEqual(ChampionRow.filter(rows, search: "ahr").map(\.name), ["Ahri"])
        XCTAssertTrue(ChampionRow.filter(rows, search: "kaisa").contains { $0.name == "Kai'Sa" })
        XCTAssertEqual(ChampionRow.filter(rows, search: "zzzz"), [])
    }

    func testAttributionLinksToAramMetaAndNowhereElse() throws {
        XCTAssertEqual(ChampionTiers.attribution, "Data: AramMeta")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("mayhem-tiers-\(UUID().uuidString).json")
        let tiers: TierSource = ChampionTiers(store: store, cacheFile: file)
        XCTAssertEqual(tiers.championURL(for: "Ahri").absoluteString, "https://arammeta.com/en/champions/ahri/?ref=mayhem")
        XCTAssertEqual(tiers.championURL(for: "NoSuchChampion"), ChampionTiers.siteURL)
        for champion in store.champions {
            XCTAssertEqual(tiers.championURL(for: champion.id).host, "arammeta.com", champion.id)
        }
        XCTAssertEqual(NoTiers().championURL(for: "Ahri"), ChampionTiers.siteURL)
        XCTAssertNil(tiers.patch, "no labels until a fetch succeeds")
        XCTAssertEqual(tiers.label(for: "Ahri"), .unranked)
    }

    func testPlayAsksForPermissionFirstAndOffersTheDemoOtherwise() {
        var state = AppState()
        state.permission = .missing
        let missing = PlayStatus.make(state: state, league: .notRunning)
        XCTAssertEqual(missing.action, .grantScreenRecording)
        XCTAssertEqual(missing.action.title, "Grant Screen Recording")
        XCTAssertEqual(missing.sentence, "Waiting for League")
        XCTAssertTrue(missing.detail.contains(Readiness.restartHint))

        state.permission = .granted
        XCTAssertEqual(PlayStatus.make(state: state, league: .notRunning).action, .tryDemo)
        XCTAssertEqual(PlayStatus.make(state: state, league: .clientOpen).sentence, "League is open")
        XCTAssertEqual(PlayStatus.make(state: state, league: .loading).sentence, "Game loading")

        state.snapshot = GameSnapshot(gameMode: "KIWI", gameTime: 10, championName: "Ahri", rawChampionName: "", level: 7, items: [])
        let playing = PlayStatus.make(state: state, league: .inGame(mode: "KIWI", level: 7, offersAugments: true))
        XCTAssertEqual(playing.sentence, "In game: Ahri, level 7")
        XCTAssertEqual(playing.action, .tryDemo)
        let other = PlayStatus.make(state: state, league: .inGame(mode: "CLASSIC", level: 7, offersAugments: false))
        XCTAssertTrue(other.detail.contains("no augments"))

        state.simulation = true
        state.permission = .missing
        let demo = PlayStatus.make(state: state, league: .notRunning)
        XCTAssertEqual(demo.sentence, "Demo running")
        XCTAssertEqual(demo.action, .stopDemo)
    }

    func testPlaceholderTipIsNeverShown() {
        XCTAssertEqual(RerollTips.shown([RerollTips.placeholder]), [])
        XCTAssertEqual(RerollTips.shown(["Each card has its own reroll.", RerollTips.placeholder]), ["Each card has its own reroll."])
        for tip in RerollTips.shown(store.rerollTips) {
            XCTAssertNotEqual(tip, RerollTips.placeholder)
        }
    }

    func testIconKeysCoverTheChampionAndEveryKnownItem() {
        let content = OverlayContent(
            frame: .zero, windowLayer: 0, slots: [nil, nil, nil],
            champion: OverlayContent.Champion(id: "Ahri", name: "Ahri", role: nil),
            builds: [
                OverlayContent.Build(name: "A", reason: "r", items: [.init(id: 1, name: "One"), .init(id: nil, name: "Unknown")]),
                OverlayContent.Build(name: "B", reason: "r", items: [.init(id: 2, name: "Two"), .init(id: 1, name: "One")]),
            ],
            simulation: false
        )
        XCTAssertEqual(Set(IconCache.keys(for: content)), [.champion("Ahri"), .item(1), .item(2)])
    }

    @MainActor
    func testOfflineIconsStayPlaceholdersAndNeverBlock() async {
        let icons = IconCache(store: nil)
        XCTAssertNil(icons.image(.item(3089)))
        icons.preload([.item(3089), .champion("Ahri")])
        await icons.settle([.item(3089), .champion("Ahri")])
        XCTAssertNil(icons.image(.item(3089)))
        XCTAssertNil(icons.image(.champion("Ahri")))
    }

    @MainActor
    func testOverlayNeverTakesFocusOrClicks() throws {
        let model = AppModel(store: store, log: DiagnosticsLog(), icons: IconCache(store: nil), offscreen: true)
        let overlay = OverlayController(model: model, offscreen: true)
        let frame = CGRect(x: 0, y: 0, width: 1280, height: 720)
        let fixture = try XCTUnwrap(OverlayFixture.make(.picker, store: store))
        overlay.present(fixture.content(store: store, frame: frame))
        let panel = overlay.panel
        XCTAssertTrue(panel.ignoresMouseEvents)
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertEqual(panel.sharingType, .none, "the overlay never lands in a capture")
        XCTAssertTrue(panel.collectionBehavior.contains(.fullScreenAuxiliary))
    }

    func testScreenshotFixtures() throws {
        let picker = try XCTUnwrap(OverlayFixture.make(.picker, store: store))
        XCTAssertEqual(picker.names, ["Jeweled Gauntlet", "Eureka", "Mystic Punch"])
        XCTAssertEqual(picker.champion, "Ahri")
        let frame = CGRect(x: 0, y: 0, width: 1280, height: 720)
        XCTAssertEqual(picker.content(store: store, frame: frame).slots.map { $0?.title }, picker.names)

        let partial = try XCTUnwrap(OverlayFixture.make(.pickerPartial, store: store))
        XCTAssertEqual(partial.content(store: store, frame: frame).slots.map { $0?.title }, ["Jeweled Gauntlet", nil, "Mystic Punch"])

        XCTAssertEqual(OverlayFixture.make(.pickerLight, store: store)?.backdrop, .light)
        XCTAssertEqual(OverlayFixture.make(.buildsMissingIcons, store: store)?.offline, true)
        XCTAssertNil(OverlayFixture.make(.mainPlay, store: store))

        let long = OverlayFixture.longest(store: store)
        XCTAssertEqual(Set(long.names).count, 3)
        let longestName = try XCTUnwrap(store.augments.map(\.name).max { $0.count < $1.count })
        XCTAssertTrue(long.names.contains { $0.count >= longestName.count - 2 })
        XCTAssertEqual(long.content(store: store, frame: frame).slots.compactMap { $0 }.count, 3)
    }
}
