import AppKit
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

    private func allCards() throws -> [OverlayContent.Card] {
        let store = try ContentStore.bundled()
        let engine = NoteEngine(store: store)
        let ids = store.augments.map(\.id)
        var cards: [OverlayContent.Card] = []
        for champion in store.champions where champion.hasProfile {
            cards += engine.notes(champion: champion.name, augmentIDs: ids).cards.map(OverlayContent.card)
        }
        return cards
    }

    /// Measured in a real four-card offer: cards start 17.8% down, the first spans 12.9% to 29.5% across.
    func testBadgesSitJustAboveTheirCards() {
        for size in sizes + [CGSize(width: 2304, height: 1296)] {
            for count in [3, 4] {
                let metrics = OverlayMetrics.fitted(to: size).columns(count)
                let layout = BadgeLayout.make(window: size, height: 1000, metrics: metrics)
                XCTAssertEqual(layout.frames.count, count)
                for (frame, centre) in zip(layout.frames, metrics.slotCentres) {
                    XCTAssertEqual(frame.midX, centre * size.width, accuracy: 1, "\(size)")
                    XCTAssertGreaterThanOrEqual(frame.minY, metrics.edgeInset, "\(size)")
                    XCTAssertLessThan(frame.maxY, size.height * (count == 4 ? 0.178 : 0.15), "\(size)")
                    XCTAssertGreaterThanOrEqual(frame.minX, 0)
                    XCTAssertLessThanOrEqual(frame.maxX, size.width)
                }
                for (left, right) in zip(layout.frames, layout.frames.dropFirst()) {
                    XCTAssertLessThan(left.maxX, right.minX, "badges never touch: \(size)")
                }
            }
        }
        let real = BadgeLayout.make(window: CGSize(width: 2304, height: 1296), height: 100, metrics: OverlayMetrics.fitted(to: CGSize(width: 2304, height: 1296)).columns(4))
        XCTAssertGreaterThanOrEqual(real.frames[0].minX, 2304 * 0.125)
        XCTAssertLessThanOrEqual(real.frames[0].maxX, 2304 * 0.30)
    }

    func testEveryBadgeFitsAboveTheCards() throws {
        let cards = try allCards()
        XCTAssertGreaterThan(cards.count, 1000)
        // The only rendered strings are 0...10, a dash and the optional question mark.
        // Check every state, including the widest score, at every supported size.
        for size in sizes + [CGSize(width: 2304, height: 1296)] {
            for count in [3, 4] {
                let m = OverlayMetrics.fitted(to: size).columns(count)
                let layout = BadgeLayout.make(window: size, height: m.scoreSize, metrics: m)
                XCTAssertTrue(layout.frames.allSatisfy { $0.height == m.scoreSize })
                let font = NSFont.monospacedDigitSystemFont(ofSize: m.scoreFontSize, weight: .semibold)
                let cue = NSFont.systemFont(ofSize: m.scoreFontSize * 0.58, weight: .semibold)
                let inset = ("?" as NSString).size(withAttributes: [.font: cue]).width + m.scoreSize * 0.18
                for score in (0...10).map(String.init) + ["—"] {
                    let size = (score as NSString).size(withAttributes: [.font: font])
                    XCTAssertLessThan(size.width + 2 * inset, layout.width)
                    XCTAssertLessThanOrEqual(size.height, m.scoreSize)
                }
            }
        }
        XCTAssertTrue(cards.allSatisfy { $0.spokenScore.hasSuffix("Fit unavailable") })
    }

    /// From the first real three-card offer: titles at 30.8%, 49.9% and 69.2% across, not where the practice picker has them.
    func testThreeRealCardsGetTheirOwnColumns() {
        XCTAssertEqual(OverlayMetrics.centres(count: 3, titles: [0.308, 0.499, 0.692]), [0.308, 0.5, 0.692])
        XCTAssertEqual(OverlayMetrics.centres(count: 3, titles: [0.499, 0.692]), [0.308, 0.5, 0.692], "one card unread")
        XCTAssertEqual(OverlayMetrics.centres(count: 3, titles: [0.26, 0.5, 0.74]), [0.26, 0.50, 0.74])
        XCTAssertEqual(OverlayMetrics.centres(count: 3, titles: []), [0.26, 0.50, 0.74])
        XCTAssertEqual(OverlayMetrics.centres(count: 3, titles: [0.284, 0.5, 0.716]), [0.26, 0.50, 0.74], "halfway keeps the standard columns")
        XCTAssertEqual(OverlayMetrics.centres(count: 4, titles: [0.21, 0.40]), [0.212, 0.404, 0.596, 0.788])
        let size = CGSize(width: 2304, height: 1296)
        let metrics = OverlayMetrics.fitted(to: size).columns(at: OverlayMetrics.realThree)
        let layout = BadgeLayout.make(window: size, height: 90, metrics: metrics)
        XCTAssertEqual(layout.frames.map { ($0.midX / size.width * 1000).rounded() / 1000 }, [0.308, 0.5, 0.692])
        XCTAssertLessThan(layout.frames[0].maxY, size.height * 0.178)
        XCTAssertGreaterThan(layout.frames[0].maxY, size.height * 0.17, "the tab sits on the card")
    }

    /// The build panel starts where the column used to stand, left of every card, and stays inside the game.
    func testBuildPanelStartsLeftOfTheCardsAndStaysInsideTheGame() {
        for size in sizes + [CGSize(width: 2304, height: 1296)] {
            let game = CGRect(origin: CGPoint(x: 100, y: 50), size: size)
            let panel = CGSize(width: BuildPlacement.width(game: size), height: 240)
            let start = BuildPlacement.frame(game: game, size: panel, place: BuildPlacement.standard(game: size))
            XCTAssertGreaterThan(panel.width, 60, "\(size)")
            XCTAssertLessThan(start.maxX, game.minX + size.width * 0.12, "left of the cards: \(size)")
            XCTAssertTrue(game.contains(start), "\(size)")
            XCTAssertLessThan(game.maxY - start.maxY, size.height * 0.3, "near the top: \(size)")

            let places: [CGPoint] = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0.5, y: 0.4), CGPoint(x: 0.99, y: 0.01)]
            for place in places {
                let frame = BuildPlacement.frame(game: game, size: panel, place: place)
                XCTAssertTrue(game.contains(frame), "dragged to \(place) in \(size)")
            }
            let dropped = BuildPlacement.frame(game: game, size: panel, place: CGPoint(x: 0.5, y: 0.4))
            let again = BuildPlacement.frame(game: game, size: panel, place: BuildPlacement.place(game: game, frame: dropped))
            XCTAssertEqual(again, dropped, "a dropped panel comes back to the same spot: \(size)")

            let moved = CGRect(origin: CGPoint(x: 900, y: 300), size: CGSize(width: size.width / 2, height: size.height / 2))
            let follows = BuildPlacement.frame(game: moved, size: panel, place: BuildPlacement.place(game: game, frame: dropped))
            XCTAssertTrue(moved.contains(follows), "the place holds when the game window changes")

            let handle = BuildPlacement.handle(panel: dropped, metrics: BuildPlacement.metrics(game: size))
            XCTAssertEqual(handle.maxY, dropped.maxY)
            XCTAssertEqual(handle.width, dropped.width)
            XCTAssertLessThan(handle.height, 80, "only the header takes clicks: \(size)")
        }
    }

    func testBuildPanelPlaceIsSavedAndBadValuesAreIgnored() throws {
        let name = "mayhem.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertNil(BuildPlacement.saved(in: defaults))
        BuildPlacement.save(CGPoint(x: 0.25, y: 0.5), in: defaults)
        XCTAssertEqual(BuildPlacement.saved(in: defaults), CGPoint(x: 0.25, y: 0.5))
        defaults.set([3.0, -1.0], forKey: BuildPlacement.key)
        XCTAssertNil(BuildPlacement.saved(in: defaults))
        defaults.set("left", forKey: BuildPlacement.key)
        XCTAssertNil(BuildPlacement.saved(in: defaults))
        BuildPlacement.save(nil, in: defaults)
        XCTAssertNil(defaults.object(forKey: BuildPlacement.key))
    }

    func testBadgeFootprintIsIndependentOfNotesAndScore() {
        let window = CGSize(width: 1280, height: 720)
        for count in [3, 4] {
            let layout = BadgeLayout.make(window: window, height: metrics.scoreSize, metrics: metrics.columns(count))
            XCTAssertEqual(layout.frames.map(\.width), Array(repeating: 76, count: count))
            XCTAssertEqual(Set(layout.frames.map(\.midY)).count, 1)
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
        XCTAssertEqual(large.leadSize, 19.5)
        XCTAssertEqual(large.captionSize, 15)
        XCTAssertEqual(large.iconSize, 36)
    }

    func testBuildColumnNeverCrossesWhereTheCardsStart() {
        for size in sizes {
            let column = BuildColumnLayout.make(window: size)
            XCTAssertLessThan(column.frame.maxX, size.width * 0.16, "\(size)")
            XCTAssertLessThanOrEqual(column.frame.width, size.width * 0.14, "\(size)")
            XCTAssertGreaterThanOrEqual(column.frame.minX, metrics.edgeInset)
            let badges = BadgeLayout.make(window: size, height: 1000, metrics: OverlayMetrics.standard.columns(4))
            XCTAssertGreaterThanOrEqual(column.frame.minY, badges.frames[0].maxY, "below the badges")
            let four = BuildColumnLayout.make(window: size, metrics: OverlayMetrics.standard.columns(4))
            XCTAssertLessThan(four.frame.maxX, size.width * 0.129, "left of the first of four cards: \(size)")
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
