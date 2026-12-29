import AppKit
import XCTest
@testable import Mayhem
@testable import MayhemCore

/// Made-up labels for tests only. The app never invents a tier.
final class SampleTiers: TierSource {
    let patch: String?
    private let labels: [String: TierLabel]

    init(store: ContentStore) {
        patch = store.patch
        let ranked = TierLabel.allCases.filter { $0 != .unranked }
        labels = Dictionary(uniqueKeysWithValues: store.champions.enumerated().map { ($1.id, ranked[($0 * 7 + 3) % ranked.count]) })
    }

    func label(for championID: String) -> TierLabel { labels[championID] ?? .unranked }
    func championURL(for championID: String) -> URL { ChampionTiers.siteURL }
}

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
        XCTAssertEqual(ahri.role, store.champion(named: "Ahri").flatMap(ChampionRole.text))
        XCTAssertFalse(ahri.builds.isEmpty)
        XCTAssertLessThanOrEqual(ahri.builds.count, NoteEngine.maxBuilds)
        for row in rows {
            if let role = row.role {
                XCTAssertTrue((2...4).contains(role.split(separator: " ").count), "\(row.name): \(role)")
            }
        }
        // A champion without a written profile has no role and no builds.
        for bare in store.champions where !bare.hasProfile {
            let row = try XCTUnwrap(rows.first { $0.id == bare.id })
            XCTAssertNil(row.role, bare.name)
        }
        XCTAssertEqual(OverlayContent.champion(named: "Nobody", store: store), OverlayContent.Champion(id: nil, name: "Nobody", role: nil))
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
        XCTAssertEqual(long.content(store: store, frame: frame).slots.compactMap { $0 }.count, 3)
    }
}

final class LobbyTests: XCTestCase {
    private var store: ContentStore!

    override func setUpWithError() throws {
        store = try ContentStore.bundled()
    }

    private final class FixedTiers: TierSource {
        let patch: String? = "16.24"
        let labels: [String: TierLabel]
        init(_ labels: [String: TierLabel]) { self.labels = labels }
        func label(for championID: String) -> TierLabel { labels[championID] ?? .unranked }
        func championURL(for championID: String) -> URL { ChampionTiers.siteURL }
    }

    func testStrongestChampionIsListedFirstAndEqualTiersKeepReadingOrder() {
        let tiers = FixedTiers(["Ahri": .t3, "Jinx": .op, "Vi": .t3, "Lux": .t1])
        let content = LobbyContent.make(championIDs: ["Ahri", "Garen", "Vi", "Lux", "Jinx"], store: store, tiers: tiers)
        XCTAssertEqual(content.rows.map(\.name), ["Jinx", "Lux", "Ahri", "Vi", "Garen"])
        let capped = LobbyContent.make(championIDs: ["Ahri", "Garen", "Vi", "Lux", "Jinx"], store: store, tiers: tiers, maxRows: 2)
        XCTAssertEqual(capped.rows.map(\.name), ["Jinx", "Lux"], "the cap drops the weakest, not the last read")
        XCTAssertEqual(capped.more, 3)
        XCTAssertNil(TierBadge.color(.unranked))
        XCTAssertEqual(Set(TierLabel.allCases.compactMap(TierBadge.color)).count, 6, "every tier has its own colour")
    }

    func testRowsKeepReadingOrderAndOnlyTheOwnChampionHasARole() {
        let content = LobbyContent.make(championIDs: ["Ahri", "Jinx", "Ahri", "NoSuchChampion"], current: "Ahri", store: store, tiers: NoTiers())
        XCTAssertEqual(content.rows.map(\.name), ["Ahri", "Jinx"])
        XCTAssertEqual(content.rows.map(\.role), [store.champion(named: "Ahri").flatMap(ChampionRole.text), nil])
        XCTAssertNotNil(content.rows[0].role)
        XCTAssertEqual(content.rows.map(\.tier), [.unranked, .unranked])
        XCTAssertEqual(content.more, 0)
        XCTAssertNil(content.emptyLine)
        XCTAssertEqual(content.footnote, "tiers not loaded")
    }

    func testCrowdedBenchIsCappedWithACount() {
        let ids = store.champions.prefix(15).map(\.id)
        let tiers = SampleTiers(store: store)
        let content = LobbyContent.make(championIDs: Array(ids), store: store, tiers: tiers)
        XCTAssertEqual(content.rows.count, LobbyContent.maxRows)
        XCTAssertEqual(content.more, 15 - LobbyContent.maxRows)
        let strongest = ids.map { tiers.label(for: $0) }.sorted { TierBadge.rank($0) < TierBadge.rank($1) }
        XCTAssertEqual(content.rows.map(\.tier), Array(strongest.prefix(LobbyContent.maxRows)), "the strongest, best first")
        XCTAssertEqual(content.footnote, "patch \(PatchName.display(store.patch)) \u{00B7} sampled games")
    }

    func testEmptyBenchSaysSo() {
        let content = LobbyContent.make(championIDs: [], store: store, tiers: NoTiers())
        XCTAssertEqual(content.rows, [])
        XCTAssertEqual(content.emptyLine, "No champions read yet")
    }

    func testListSitsOutsideTheWindowWhenTheScreenHasRoom() {
        let screen = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        let small = LobbyLayout.make(window: CGRect(x: 100, y: 100, width: 1280, height: 720), screen: screen, rows: 8, more: false)
        XCTAssertTrue(small.outside)
        XCTAssertEqual(small.frame.minX, 1388)
        XCTAssertLessThanOrEqual(small.frame.maxX, screen.maxX)
        let wide = LobbyLayout.make(window: CGRect(x: 100, y: 100, width: 1600, height: 900), screen: screen, rows: 8, more: true)
        XCTAssertFalse(wide.outside)
        XCTAssertEqual(wide.frame.maxX, 1700 - LobbyLayout.inset)
        XCTAssertEqual(wide.frame.minY, 108)
        let short = LobbyLayout.make(window: CGRect(x: 0, y: 0, width: 800, height: 200), screen: screen, rows: 10, more: true)
        XCTAssertLessThanOrEqual(short.frame.height, 200)
    }

    /// The README picture must not carry published tier data or credit a source for made-up labels.
    func testSampleListForPublicPicturesIsMadeUpAndSaysSo() throws {
        let fixture = try XCTUnwrap(LobbyFixture.make(.champSelect, store: store))
        let ids = fixture.team + fixture.bench
        let content = LobbyContent.sample(championIDs: ids, current: fixture.team.first, store: store)
        XCTAssertEqual(content, LobbyContent.sample(championIDs: ids, current: fixture.team.first, store: store))
        XCTAssertEqual(content.rows.count, ids.count)
        XCTAssertFalse(content.rows.contains { $0.tier == .unranked })
        XCTAssertGreaterThan(Set(content.rows.map(\.tier)).count, 2, "a picture of one tier explains nothing")
        XCTAssertEqual(content.credit, "Sample tiers")
        XCTAssertEqual(content.footnote, "made up for this picture")
        XCTAssertFalse((content.credit + content.footnote).contains("AramMeta"))
        let real = LobbyContent.make(championIDs: ids, store: store, tiers: NoTiers())
        XCTAssertEqual(real.credit, ChampionTiers.attribution, "the app itself always credits its source")
        XCTAssertEqual(PictureTiers().label(for: "Ahri"), PictureTiers().label(for: "Ahri"))
        XCTAssertNil(PictureTiers().patch)
    }

    func testLobbyFixtures() throws {
        let plain = try XCTUnwrap(LobbyFixture.make(.champSelect, store: store))
        XCTAssertEqual(plain.team.first, "Ahri")
        XCTAssertEqual(plain.team.count, 5)
        XCTAssertEqual(Set(plain.team + plain.bench).count, 8)
        XCTAssertGreaterThan(try XCTUnwrap(LobbyFixture.make(.champSelectCrowded, store: store)).bench.count + 5, LobbyContent.maxRows)
        XCTAssertEqual(LobbyFixture.make(.champSelectUnranked, store: store)?.ranked, false)
        XCTAssertNil(LobbyFixture.make(.picker, store: store))
    }
}
