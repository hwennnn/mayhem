import CoreGraphics
import XCTest
@testable import Mayhem
@testable import MayhemCore

final class OverlayLayoutTests: XCTestCase {
    private let metrics = OverlayMetrics.standard

    private func box(centre: CGFloat) -> CGRect {
        CGRect(x: centre - 0.06, y: 0.4, width: 0.12, height: 0.04)
    }

    private let sizes = [
        CGSize(width: 800, height: 600), CGSize(width: 1024, height: 768), CGSize(width: 1280, height: 720),
        CGSize(width: 1440, height: 900), CGSize(width: 1720, height: 720), CGSize(width: 1920, height: 1080),
        CGSize(width: 2560, height: 1440), CGSize(width: 3440, height: 1440),
    ]

    private func card(_ id: String, centre: CGFloat) -> ReadCard {
        ReadCard(augmentID: id, box: box(centre: centre))
    }

    func testBandIsDockedAtTheTopAndNeverTallerThanItsShareOfTheWindow() {
        for size in sizes {
            let band = BandLayout.make(window: size)
            XCTAssertEqual(band.frame.minY, 0, "\(size)")
            XCTAssertLessThanOrEqual(band.frame.height, size.height * 0.11, "\(size)")
            XCTAssertLessThanOrEqual(band.frame.height, metrics.bandMaxHeight, "\(size)")
            XCTAssertLessThan(BandLayout.make(window: size, needed: 1000).frame.maxY, size.height * 0.15, "\(size)")
            // The mock picker's heading starts at 15% of the height and the cards at 24%.
            XCTAssertLessThan(band.frame.maxY, size.height * 0.15, "\(size)")
        }
        XCTAssertEqual(BandLayout.make(window: CGSize(width: 1280, height: 720)).frame.height, 79)
        XCTAssertEqual(BandLayout.make(window: CGSize(width: 2560, height: 1440)).frame.height, 96)
    }

    /// Every note the bundled content can produce, at the two smallest supported windows.
    func testNoNoteIsEverCutOffAndTheBandStaysAboveTheHeading() throws {
        let store = try ContentStore.bundled()
        let engine = NoteEngine(store: store)
        let ids = store.augments.map(\.id)
        var cards: [OverlayContent.Card] = []
        var longestEffect = ""
        var longestFit = ""
        for champion in store.champions where champion.hasProfile {
            for note in engine.notes(champion: champion.name, augmentIDs: ids).cards {
                let card = OverlayContent.card(note)
                cards.append(card)
                if (card.effect?.count ?? 0) > longestEffect.count { longestEffect = card.effect ?? "" }
                if (card.fit?.count ?? 0) > longestFit.count { longestFit = card.fit ?? "" }
            }
        }
        XCTAssertGreaterThan(cards.count, 1000)
        // The worst case on one card: the longest effect with the longest fit note under the widest label.
        cards.append(OverlayContent.Card(augmentID: "worst", title: "Worst case", effect: longestEffect, fitLabel: "Tradeoff", fit: longestFit))

        for size in [CGSize(width: 1280, height: 720), CGSize(width: 1024, height: 768)] {
            let resting = BandLayout.make(window: size)
            let width = BandLayout.textWidth(columnWidth: resting.columnWidth)
            let limit = BandLayout.maxHeight(window: size)
            XCTAssertLessThan(limit, size.height * 0.15, "the heading starts at 15% in the mock and 17% in the game")
            var tallest: CGFloat = 0
            for card in cards {
                let plan = NotePlan.make(card, textWidth: width)
                XCTAssertFalse(plan.truncated, "\(Int(size.width)): \(card.title): \(card.effect ?? "") / \(card.fit ?? "")")
                XCTAssertLessThanOrEqual(plan.height, limit, "\(Int(size.width)): \(card.title)")
                XCTAssertLessThanOrEqual(plan.effectLines, size.width >= 1280 ? 2 : 3, card.title)
                XCTAssertLessThanOrEqual(plan.fitLines, 3)
                tallest = max(tallest, plan.height)
            }
            let band = BandLayout.make(window: size, needed: tallest)
            XCTAssertGreaterThanOrEqual(band.frame.height, tallest)
            XCTAssertLessThanOrEqual(band.frame.maxY, limit)
            XCTAssertGreaterThanOrEqual(BuildColumnLayout.make(window: size).frame.minY, band.frame.maxY)
        }
    }

    func testSizesGrowWithTheWindowUpToOneAndAHalfTimes() {
        let expected: [(CGSize, CGFloat)] = [
            (CGSize(width: 1024, height: 768), 1), (CGSize(width: 1280, height: 720), 1), (CGSize(width: 1720, height: 720), 1),
            (CGSize(width: 1440, height: 900), 1.1), (CGSize(width: 1920, height: 1080), 1.35),
            (CGSize(width: 2304, height: 1296), 1.5), (CGSize(width: 2560, height: 1440), 1.5), (CGSize(width: 3840, height: 2160), 1.5),
        ]
        for (size, scale) in expected {
            XCTAssertEqual(OverlayMetrics.scale(for: size), scale, accuracy: 0.001, "\(size)")
        }
        XCTAssertEqual(OverlayMetrics.fitted(to: CGSize(width: 1280, height: 720)), .standard)
        let large = OverlayMetrics.fitted(to: CGSize(width: 2304, height: 1296))
        XCTAssertEqual(large.leadSize, 18)
        XCTAssertEqual(large.captionSize, 15)
        XCTAssertEqual(large.iconSize, 36)
    }

    /// Scaled sizes in a large window must hold every note in full, as the standard sizes do in a small one.
    func testNoNoteIsCutOffAtScaledSizes() throws {
        let store = try ContentStore.bundled()
        let engine = NoteEngine(store: store)
        let ids = store.augments.map(\.id)
        var cards: [OverlayContent.Card] = []
        for champion in store.champions where champion.hasProfile {
            cards += engine.notes(champion: champion.name, augmentIDs: ids).cards.map(OverlayContent.card)
        }
        XCTAssertGreaterThan(cards.count, 1000)
        for size in [CGSize(width: 1920, height: 1080), CGSize(width: 2304, height: 1296), CGSize(width: 2560, height: 1440)] {
            let metrics = OverlayMetrics.fitted(to: size)
            let resting = BandLayout.make(window: size, metrics: metrics)
            let width = BandLayout.textWidth(columnWidth: resting.columnWidth, metrics: metrics)
            let limit = BandLayout.maxHeight(window: size, metrics: metrics)
            for card in cards {
                let plan = NotePlan.make(card, textWidth: width, metrics: metrics)
                XCTAssertFalse(plan.truncated, "\(Int(size.width)): \(card.title)")
                XCTAssertLessThanOrEqual(plan.height, limit, "\(Int(size.width)): \(card.title)")
            }
            XCTAssertGreaterThanOrEqual(BuildColumnLayout.make(window: size, metrics: metrics).frame.minY, limit)
        }
    }

    func testShortNotesKeepTheBandAtItsRestingHeightAndRegularSize() {
        let card = OverlayContent.Card(augmentID: "a", title: "Eureka", effect: "Short effect.", fitLabel: "Synergy", fit: "Short note.")
        let plan = NotePlan.make(card, textWidth: 291)
        XCTAssertEqual(plan.effectLines, 1)
        XCTAssertEqual(plan.fitLines, 1)
        XCTAssertEqual(plan.fitSize, metrics.bodySize)
        XCTAssertFalse(plan.truncated)
        let size = CGSize(width: 1280, height: 720)
        XCTAssertEqual(BandLayout.make(window: size, needed: plan.height).frame.height, 79)
        XCTAssertEqual(BandLayout.make(window: size, needed: 500).frame.height, BandLayout.maxHeight(window: size))
        XCTAssertEqual(NotePlan.make(nil, textWidth: 291).fitLines, 0)
        let long = String(repeating: "word ", count: 80)
        XCTAssertTrue(NotePlan.make(OverlayContent.Card(augmentID: "a", title: "t", effect: "e", fitLabel: nil, fit: long), textWidth: 291).truncated)
    }

    func testEveryColumnIsCentredOnItsSlot() {
        for size in sizes {
            let band = BandLayout.make(window: size)
            XCTAssertEqual(band.columnMinXs.count, 3)
            for (minX, centre) in zip(band.columnMinXs, metrics.slotCentres) {
                XCTAssertEqual(minX + band.columnWidth / 2, centre * size.width, accuracy: 1, "\(size)")
            }
            XCTAssertGreaterThanOrEqual(band.frame.minX, 0)
            XCTAssertLessThanOrEqual(band.frame.maxX, size.width)
            XCTAssertEqual(band.frame.width, band.columnWidth * 3, accuracy: 2)
        }
        XCTAssertEqual(metrics.slotCentres, [0.26, 0.50, 0.74])
    }

    func testBuildColumnNeverCrossesWhereTheCardsStart() {
        for size in sizes {
            let column = BuildColumnLayout.make(window: size)
            XCTAssertLessThan(column.frame.maxX, size.width * 0.16, "\(size)")
            XCTAssertLessThanOrEqual(column.frame.width, size.width * 0.14, "\(size)")
            XCTAssertGreaterThanOrEqual(column.frame.minX, metrics.edgeInset)
            XCTAssertGreaterThanOrEqual(column.frame.minY, BandLayout.make(window: size).frame.maxY, "below the band")
            XCTAssertLessThanOrEqual(column.frame.maxY, size.height)
        }
    }

    /// The champion's role and every build's "name  reason" line fit the build column without an ellipsis,
    /// at the narrow 1024 window and at the usual widths, for every champion in the content.
    func testRoleAndBuildReasonsAreNeverCutOffInTheBuildColumn() throws {
        let store = try ContentStore.bundled()
        let windows: [CGSize] = [CGSize(width: 1024, height: 576), CGSize(width: 1024, height: 768), CGSize(width: 1280, height: 720), CGSize(width: 1920, height: 1080)]
        for window in windows {
            let column: CGFloat = BuildColumnLayout.make(window: window, metrics: metrics).frame.width
            var tallest: CGFloat = 0
            for profile in store.champions where profile.hasProfile {
                var height: CGFloat = 2 * metrics.buildPadding
                if let role = ChampionRole.text(for: profile) {
                    let lines: Int = BuildColumnLayout.roleLines(role, column: column, metrics: metrics)
                    XCTAssertLessThanOrEqual(lines, BuildColumnLayout.roleMaxLines, "\(profile.name) role at \(Int(window.width)): \(role)")
                    height += max(metrics.portraitSize, NotePlan.lineHeight(metrics.leadSize) + CGFloat(lines) * NotePlan.lineHeight(metrics.captionSize))
                }
                for path in profile.builds.prefix(NoteEngine.maxBuilds) {
                    let build = OverlayContent.build(path, store: store)
                    let lines: Int = BuildColumnLayout.reasonLines(build, column: column, metrics: metrics)
                    XCTAssertLessThanOrEqual(lines, BuildColumnLayout.reasonMaxLines, "\(profile.name) \(build.name) at \(Int(window.width))")
                    height += 8 + CGFloat(lines) * NotePlan.lineHeight(metrics.bodySize) + 4 + metrics.iconSize
                }
                tallest = max(tallest, height)
            }
            let room: CGFloat = BuildColumnLayout.make(window: window, metrics: metrics).frame.height
            XCTAssertLessThanOrEqual(tallest, room, "the tallest build column fits under the band at \(Int(window.width))x\(Int(window.height))")
        }
        // The measurement is real: a role this long does wrap in the narrow column.
        let narrow: CGFloat = BuildColumnLayout.make(window: windows[0], metrics: metrics).frame.width
        XCTAssertGreaterThan(BuildColumnLayout.roleLines("Marksman, swinging skirmisher", column: narrow, metrics: metrics), 1)
    }

    func testIconRowsFitInsideTheBuildColumn() {
        for size in sizes {
            let width = BuildColumnLayout.make(window: size).frame.width
            let count = BuildColumnLayout.iconsPerRow(width: width)
            let used = CGFloat(count) * metrics.iconSize + CGFloat(max(0, count - 1)) * metrics.iconGap
            XCTAssertLessThanOrEqual(used, width - 2 * metrics.buildPadding, "\(size)")
            XCTAssertGreaterThanOrEqual(count, 3, "\(size)")
        }
        XCTAssertEqual(BuildColumnLayout.iconsPerRow(width: 0), 0)
        XCTAssertTrue((22...24).contains(metrics.iconSize))
    }

    func testOneTypeScaleOfThreeSizes() {
        XCTAssertEqual(Set([metrics.leadSize, metrics.bodySize, metrics.captionSize]).count, 3)
        XCTAssertGreaterThanOrEqual(metrics.backingOpacity, 0.8, "readable over a white backdrop")
    }

    func testCardsSnapToTheNearestSlot() {
        XCTAssertEqual(SlotLayout.slot(for: card("a", centre: 0.285)), 0)
        XCTAssertEqual(SlotLayout.slot(for: card("a", centre: 0.24)), 0)
        XCTAssertEqual(SlotLayout.slot(for: card("a", centre: 0.51)), 1)
        XCTAssertEqual(SlotLayout.slot(for: card("a", centre: 0.715)), 2)
        XCTAssertEqual(SlotLayout.slot(for: card("a", centre: 0.95)), 2)
        // The slot Core reports wins over the box.
        XCTAssertEqual(SlotLayout.slot(for: ReadCard(augmentID: "a", box: box(centre: 0.26), slot: 2)), 2)
    }

    func testAssignKeepsScreenOrderAndLeavesUnreadSlotsEmpty() {
        func ids(_ cards: [ReadCard]) -> [String?] { SlotLayout.assign(cards).map { $0?.augmentID } }
        XCTAssertEqual(ids([card("a", centre: 0.26), card("c", centre: 0.74)]), ["a", nil, "c"])
        XCTAssertEqual(ids([card("b", centre: 0.5)]), [nil, "b", nil])
        XCTAssertEqual(ids([]), [nil, nil, nil])
        // Jitter from one reading to the next does not move a card to another slot.
        XCTAssertEqual(ids([card("a", centre: 0.27), card("b", centre: 0.49), card("c", centre: 0.75)]), ["a", "b", "c"])
        // The reader's order does not matter, only where the card is.
        XCTAssertEqual(ids([card("c", centre: 0.74), card("a", centre: 0.26)]), ["a", nil, "c"])
    }

    func testTwoCardsInOneSlotKeepTheFirst() {
        let slots = SlotLayout.assign([card("a", centre: 0.25), card("x", centre: 0.3), card("c", centre: 0.74)])
        XCTAssertEqual(slots.map { $0?.augmentID }, ["a", nil, "c"])
    }

    func testPlaceholderLetters() {
        XCTAssertEqual(IconPlaceholder.letters(for: "Luden's Echo"), "LE")
        XCTAssertEqual(IconPlaceholder.letters(for: "Rabadon's Deathcap"), "RD")
        XCTAssertEqual(IconPlaceholder.letters(for: "Shadowflame"), "SH")
        XCTAssertEqual(IconPlaceholder.letters(for: "Blade of the Ruined King"), "BO")
        XCTAssertEqual(IconPlaceholder.letters(for: ""), "")
    }

    func testTopLeftFrameConvertsToAppKit() {
        let frame = ScreenGeometry.appKitFrame(fromTopLeft: CGRect(x: 100, y: 50, width: 1280, height: 720), primaryScreenHeight: 1117)
        XCTAssertEqual(frame, CGRect(x: 100, y: 347, width: 1280, height: 720))
        // A display above the primary one has a negative top-left y.
        let above = ScreenGeometry.appKitFrame(fromTopLeft: CGRect(x: 0, y: -1080, width: 1920, height: 1080), primaryScreenHeight: 1117)
        XCTAssertEqual(above.minY, 1117)
    }

    func testCaptureHasALongEdgeOf2048AndNeverGoesAboveTwoTimes() {
        let large = ScreenGeometry.captureSize(window: CGSize(width: 2560, height: 1440))
        XCTAssertEqual(large.width, 2048)
        XCTAssertEqual(large.height, 1152)
        let medium = ScreenGeometry.captureSize(window: CGSize(width: 1728, height: 1117))
        XCTAssertEqual(medium.width, 2048)
        XCTAssertEqual(ScreenGeometry.captureScale(window: CGSize(width: 1280, height: 720)), 1.6)
        let small = ScreenGeometry.captureSize(window: CGSize(width: 800, height: 600))
        XCTAssertEqual(small.width, 1600)
        XCTAssertEqual(small.height, 1200)
        let tall = ScreenGeometry.captureSize(window: CGSize(width: 1024, height: 2048))
        XCTAssertEqual(tall.height, 2048)
    }

    func testOverlayLevelIsAboveTheShieldAndTheGameWindow() {
        let shield = Int(CGShieldingWindowLevel())
        XCTAssertEqual(OverlayPanel.level(aboveWindowLayer: 0).rawValue, shield + 1)
        XCTAssertEqual(OverlayPanel.level(aboveWindowLayer: shield + 5).rawValue, shield + 6)
    }

    func testGameIsRecognisedWhateverTheCaseOfItsBundleID() {
        XCTAssertTrue(GameApp.isGame(bundleID: "com.riotgames.LeagueofLegends.GameClient", name: "League of Legends"))
        XCTAssertTrue(GameApp.isGame(bundleID: "com.riotgames.leagueoflegends.gameclient", name: nil))
        XCTAssertTrue(GameApp.isGame(bundleID: nil, name: "League of Legends"))
        XCTAssertFalse(GameApp.isGame(bundleID: "com.apple.finder", name: "Finder"))
    }

    func testLauncherIsTheClientAndNeverTheGame() {
        for id in ["com.riotgames.LeagueofLegends.LeagueClientUx", "com.riotgames.leagueoflegends.leagueclientuxrender", "com.riotgames.LeagueofLegends.LeagueClient"] {
            XCTAssertTrue(GameApp.isClient(bundleID: id), id)
            XCTAssertFalse(GameApp.isGame(bundleID: id, name: "League of Legends"), id)
        }
        XCTAssertFalse(GameApp.isClient(bundleID: "com.riotgames.leagueoflegends.gameclient"))
        XCTAssertFalse(GameApp.isClient(bundleID: nil))
    }

    func testLargestWindowThatIsBigEnoughIsTheGameWindow() {
        let sizes = [CGSize(width: 64, height: 64), CGSize(width: 1280, height: 720), CGSize(width: 1920, height: 1080), CGSize(width: 3000, height: 100)]
        XCTAssertEqual(GameApp.pickWindow(sizes: sizes), 2)
        XCTAssertNil(GameApp.pickWindow(sizes: [CGSize(width: 200, height: 100)]))
        XCTAssertNil(GameApp.pickWindow(sizes: []))
    }

    func testLaunchOptions() {
        XCTAssertEqual(LaunchOptions.parse(["Mayhem"]), LaunchOptions())
        XCTAssertEqual(LaunchOptions.parse(["Mayhem", "--demo"]), LaunchOptions(demo: true))
        XCTAssertEqual(LaunchOptions.parse(["Mayhem", "--demo-screenshot", "out.png"]), LaunchOptions(screenshotPath: "out.png"))
        XCTAssertEqual(LaunchOptions.parse(["Mayhem", "--self-test"]), LaunchOptions(selfTest: true))
        XCTAssertEqual(
            LaunchOptions.parse(["Mayhem", "--rehearse", "--report", "r.json", "--seed", "7"]),
            LaunchOptions(rehearse: true, reportPath: "r.json", seed: 7)
        )
        XCTAssertEqual(LaunchOptions.parse(["Mayhem", "-psn_0_1"]), LaunchOptions())
        XCTAssertEqual(
            LaunchOptions.parse(["Mayhem", "--screenshot", "picker-light", "p.png"])?.screenshot,
            Screenshots.Request(view: .pickerLight, path: "p.png", size: nil, dark: true)
        )
        XCTAssertEqual(
            LaunchOptions.parse(["Mayhem", "--screenshot", "main-play", "m.png", "--size", "900x700", "--appearance", "light"])?.screenshot,
            Screenshots.Request(view: .mainPlay, path: "m.png", size: CGSize(width: 900, height: 700), dark: false)
        )
        XCTAssertNil(LaunchOptions.parse(["Mayhem", "--screenshot", "nonsense", "p.png"]))
        XCTAssertNil(LaunchOptions.parse(["Mayhem", "--screenshot", "picker"]))
        XCTAssertNil(LaunchOptions.parse(["Mayhem", "--size", "900x700"]), "a size needs --screenshot")
        XCTAssertNil(LaunchOptions.parse(["Mayhem", "--screenshot", "picker", "p.png", "--size", "big"]))
        XCTAssertTrue(LaunchOptions.parse(["Mayhem", "--screenshot", "picker", "p.png"])?.isHeadless == true)
        XCTAssertNil(LaunchOptions.parse(["Mayhem", "--demo-screenshot"]))
        XCTAssertNil(LaunchOptions.parse(["Mayhem", "--report", "r.json"]), "a report needs --rehearse")
        XCTAssertNil(LaunchOptions.parse(["Mayhem", "--rehearse", "--seed", "x"]))
        XCTAssertNil(LaunchOptions.parse(["Mayhem", "--nonsense"]))
        XCTAssertTrue(LaunchOptions(selfTest: true).isHeadless)
        XCTAssertFalse(LaunchOptions(demo: true).isHeadless)
    }
}
