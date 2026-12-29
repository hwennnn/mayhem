import XCTest
@testable import MayhemCore

final class CardReaderTests: XCTestCase {
    private var store: ContentStore!
    private var matcher: NameMatcher!
    private let size = CGSize(width: 1920, height: 1080)
    private let offer = ["Blunt Force", "Typhoon", "Master of Duality"]

    override func setUpWithError() throws {
        store = try ContentStore.bundled()
        matcher = NameMatcher(augments: store.augments)
    }

    private func names(_ reading: PickerReading?) -> [String]? {
        reading?.cards.compactMap { store.augment(id: $0.augmentID)?.name }
    }

    private func line(_ text: String, x: CGFloat, y: CGFloat = 0.38, width: CGFloat = 0.12, confidence: Float = 1) -> TextLine {
        TextLine(text: text, box: CGRect(x: x - width / 2, y: y - 0.0125, width: width, height: 0.025), confidence: confidence)
    }

    private func read(_ lines: TextLine...) -> PickerReading? {
        CardReader.reading(in: lines, matcher: matcher)
    }

    /// Line boxes as the real game gave them in a first ARAM Mayhem match (2304x1296 window): four cards
    /// under "Choose from 4 Augments!", one of them set in capitals.
    private func realFour(third: String = "Sap Magic") -> [TextLine] {
        func real(_ text: String, cx: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat) -> TextLine {
            TextLine(text: text, box: CGRect(x: cx - w / 2, y: y, width: w, height: h))
        }
        return [
            real("Choose from 4 Augments!", cx: 0.495, y: 0.289, w: 0.161, h: 0.026),
            real("It's Killing Time", cx: 0.212, y: 0.401, w: 0.079, h: 0.024),
            real("CRIMSON COBALT", cx: 0.403, y: 0.401, w: 0.097, h: 0.019),
            real(third, cx: 0.596, y: 0.401, w: 0.052, h: 0.024),
            real("Upgrade Sheen", cx: 0.788, y: 0.401, w: 0.072, h: 0.024),
            real("Damage", cx: 0.21, y: 0.43, w: 0.03, h: 0.014),
            real("After casting your Ultimate, mark all", cx: 0.21, y: 0.47, w: 0.11, h: 0.014),
        ]
    }

    /// In a real game a whole-band read took three to nine seconds while the title strip alone takes under one.
    /// The strip is the reading only when it names every card; otherwise the whole band is read as before.
    func testTitleStripAloneIsEnoughOnlyWhenItNamesEveryCard() throws {
        let strip = CardReader.titleStrip
        let inStrip = realFour().filter { strip.contains(CGPoint(x: $0.box.midX, y: $0.box.midY)) }
        XCTAssertEqual(inStrip.map(\.text), ["Choose from 4 Augments!", "It's Killing Time", "CRIMSON COBALT", "Sap Magic", "Upgrade Sheen", "Damage"], "heading, titles and tags, no body text")
        XCTAssertTrue(CardReader.namesEveryCard(CardReader.picker(in: inStrip, matcher: matcher), lines: inStrip))
        // Three real cards: titles at 30.8%, 49.9% and 69.2% across.
        let three = [("King Me", 0.308), ("Symphony of War", 0.499), ("Deft", 0.692)].map {
            TextLine(text: $0.0, box: CGRect(x: $0.1 - 0.04, y: 0.4, width: 0.08, height: 0.024))
        }
        XCTAssertTrue(CardReader.namesEveryCard(CardReader.picker(in: three, matcher: matcher), lines: three))

        let oneUnknown = realFour(third: "Zzzz Qqqq").filter { strip.contains(CGPoint(x: $0.box.midX, y: $0.box.midY)) }
        XCTAssertFalse(CardReader.namesEveryCard(CardReader.picker(in: oneUnknown, matcher: matcher), lines: oneUnknown), "a card without a name sends the read to the whole band")
        // The same with the heading hidden, as a kill banner hides it: three names must not pass for a three-card offer.
        let hidden = Array(oneUnknown.dropFirst())
        XCTAssertNotNil(CardReader.picker(in: hidden, matcher: matcher))
        XCTAssertFalse(CardReader.namesEveryCard(CardReader.picker(in: hidden, matcher: matcher), lines: hidden))
        XCTAssertFalse(CardReader.namesEveryCard(nil, lines: inStrip))
        // Ordinary play: chat and names in the strip, no augment name. The whole band is then not read at all.
        let play = ["Volibear", "ACE!", "has slain an enemy", "Shop [P]"].enumerated().map {
            TextLine(text: $0.element, box: CGRect(x: 0.2 + CGFloat($0.offset) * 0.15, y: 0.2, width: 0.08, height: 0.02))
        }
        XCTAssertFalse(CardReader.hintsAtPicker(play, matcher: matcher))
        XCTAssertTrue(CardReader.hintsAtPicker(play + [inStrip[1]], matcher: matcher), "one name is a hint")
        XCTAssertTrue(CardReader.hintsAtPicker([inStrip[0]], matcher: matcher), "so is the heading alone")
        XCTAssertTrue(CardReader.band.contains(strip), "the strip is part of the band the rules already cover")
    }

    /// Labels from real games' traces, with their real places in the strip.
    func testShopIsKnownByItsOwnLabels() {
        func line(_ text: String, _ x: CGFloat, _ y: CGFloat) -> TextLine { TextLine(text: text, box: CGRect(x: x, y: y, width: 0.05, height: 0.014)) }
        XCTAssertTrue(CardReader.showsShop([line("All Items", 0.381, 0.22)]))
        XCTAssertTrue(CardReader.showsShop([line("PURCHASE COMPONENTS", 0.725, 0.452)]))
        XCTAssertTrue(CardReader.showsShop([line("PURCHASE", 0.76, 0.452)]))
        XCTAssertTrue(CardReader.showsShop([line("Sells for: 2100 (70%)", 0.759, 0.417)]))
        XCTAssertFalse(CardReader.showsShop([line("Shop [P]", 0.05, 0.43), line("has purchased Control Ward", 0.1, 0.4), line("EPIC", 0.38, 0.28)]))
        XCTAssertFalse(CardReader.showsShop(realFour()), "an augment offer is not the shop")
        XCTAssertFalse(CardReader.showsShop([]))
    }

    func testRealFourCardOfferIsReadIntoFourSlots() throws {
        let reading = try XCTUnwrap(CardReader.reading(in: realFour(), matcher: matcher))
        XCTAssertTrue(reading.headingVisible)
        XCTAssertEqual(reading.slots.count, 4)
        XCTAssertEqual(names(reading), ["It's Killing Time", "CRIMSON COBALT", "Sap Magic", "Upgrade Sheen"])
        XCTAssertEqual(reading.cards.map(\.slot), [0, 1, 2, 3])
        XCTAssertTrue(reading.exactTriple)

        // A title the content does not know leaves its own column unreadable and the others in place.
        let unknown = realFour().map { $0.text == "CRIMSON COBALT" ? TextLine(text: "NOT A REAL NAME", box: $0.box) : $0 }
        let partial = try XCTUnwrap(CardReader.reading(in: unknown, matcher: matcher))
        XCTAssertEqual(partial.cards.map(\.slot), [0, 2, 3])
        XCTAssertEqual(partial.slots[1], .unreadable)

        var tracker = SessionTracker(pickLevels: store.pickLevels)
        let snapshot = GameSnapshot(gameMode: "KIWI", gameTime: 60, championName: "Jarvan IV", rawChampionName: "", level: 3, items: [])
        _ = tracker.apiResult(LiveFetch(state: .inGame(snapshot), outcome: .ok), now: 0)
        _ = tracker.reading(reading, generation: 1, now: 1)
        let offer = try XCTUnwrap(tracker.reading(reading, generation: 2, now: 2).offer)
        XCTAssertEqual(offer.slotCount, 4)
        XCTAssertEqual(offer.cards.map(\.slot), [0, 1, 2, 3])

        // A reroll of one card changes that column only.
        let rerolled = try XCTUnwrap(CardReader.reading(in: realFour(third: "Jeweled Gauntlet"), matcher: matcher))
        _ = tracker.reading(rerolled, generation: 3, now: 3)
        let after = try XCTUnwrap(tracker.reading(rerolled, generation: 4, now: 4).offer)
        XCTAssertEqual(after.cards.first { $0.slot == 2 }?.augmentID, rerolled.cards.first { $0.slot == 2 }?.augmentID)
        XCTAssertEqual(after.cards.map(\.slot), [0, 1, 2, 3])
    }

    func testFourLayoutColumnsSitOnTheMeasuredCentres() {
        let layout = WexiSlots.Layout.four
        XCTAssertEqual([0.212, 0.403, 0.596, 0.788].map { layout.slot(forX: $0) }, [0, 1, 2, 3])
        XCTAssertEqual(WexiSlots.Layout.three.boundaries, WexiSlots.boundaries)
        XCTAssertTrue(WexiSlots.isHeading("Choose from 4 Augments!", midY: 0.3))
        XCTAssertEqual(WexiSlots.headingCount(NameMatcher.normalise("Choose from 3 Augments!")), 3)
    }

    func testReadsThreeCardsIntoTheirSlots() async throws {
        let image = MockPicker.render(names: ["Get Excited!", "Big Brain", "Blunt Force"], size: size)
        XCTAssertEqual([image.width, image.height], [1920, 1080])
        let read = await CardReader.read(image, matcher: matcher)
        let reading = try XCTUnwrap(read)
        XCTAssertEqual(names(reading), ["Get Excited!", "Big Brain", "Blunt Force"])
        XCTAssertEqual(reading.cards.map(\.slot), [0, 1, 2])
        XCTAssertTrue(reading.exactTriple)
        XCTAssertTrue(reading.headingVisible)
        XCTAssertEqual(reading.cards.map(\.box.midX), WexiSlots.centres, accuracy: 0.02)
        for card in reading.cards {
            XCTAssertTrue(WexiSlots.titleBand.contains(CGPoint(x: card.box.midX, y: card.box.midY)))
        }
    }

    /// On a 21:9 or 32:9 screen the game keeps its interface 16:9 in the middle, so the cards sit closer
    /// together as a share of the window.
    func testReadsAPickerCentredOnAWiderScreen() async throws {
        let picker = MockPicker.render(names: offer, size: size)
        for (width, height) in [(2560, 1080), (3440, 1440)] {
            let wide = try XCTUnwrap(Self.centred(picker, width: width, height: height))
            let reading = await CardReader.read(wide, matcher: matcher)
            XCTAssertEqual(names(reading), offer, "\(width)x\(height)")
            XCTAssertEqual(reading?.cards.map(\.slot), [0, 1, 2], "\(width)x\(height)")
        }
    }

    /// At 32:9 a centred picker puts the outer cards inside the middle slot's share of the window.
    /// Where the game really draws them there is unknown, so the reader does not guess: it may miss
    /// the outer cards, and it must not put a name in the wrong slot.
    func testSuperWideScreenNeverPutsANameInTheWrongSlot() async throws {
        let picker = MockPicker.render(names: offer, size: size)
        let wide = try XCTUnwrap(Self.centred(picker, width: 3840, height: 1080))
        let reading = await CardReader.read(wide, matcher: matcher)
        for card in reading?.cards ?? [] {
            let name = try XCTUnwrap(store.augment(id: card.augmentID)?.name)
            XCTAssertEqual(offer.firstIndex(of: name), card.slot, name)
        }
    }

    private static func centred(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info
        ) else { return nil }
        context.setFillColor(CGColor(red: 0.05, green: 0.07, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let inner = CGFloat(height) * CGFloat(image.width) / CGFloat(image.height)
        context.draw(image, in: CGRect(x: (CGFloat(width) - inner) / 2, y: 0, width: inner, height: CGFloat(height)))
        return context.makeImage()
    }

    /// A scaled Mac display captures at 1.5 or 1.6 pixels per point. There the two lines of a wrapped
    /// name come back with heights up to 1.55 apart, which the old 1.5 limit refused to join.
    func testJoinsAWrappedNameWhoseLinesDifferInHeight() async {
        let offer = ["First-Aid Kit", "Dawnbringer's Resolve", "Mountain Soul"]
        for scale in [CGFloat(1.5), 1.6] {
            let image = MockPicker.render(.picker(names: offer), size: CGSize(width: 1440, height: 900), scale: scale)
            let reading = await CardReader.read(image, matcher: matcher)
            XCTAssertEqual(names(reading), offer, "scale \(scale)")
        }
        let upper = TextLine(text: "Dawnbringer's", box: CGRect(x: 0.4425, y: 0.3665, width: 0.115, height: 0.031))
        let lower = TextLine(text: "Resolve", box: CGRect(x: 0.469, y: 0.401, width: 0.062, height: 0.02))
        XCTAssertEqual(names(read(line("Deft", x: 0.26), upper, lower, line("RISE", x: 0.74))), ["Deft", "Dawnbringer's Resolve", "RISE"])
    }

    /// Body text under a title is much smaller than the title and must not be joined to it.
    func testDoesNotJoinATitleToSmallTextUnderIt() {
        let title = TextLine(text: "Jeweled", box: CGRect(x: 0.44, y: 0.3675, width: 0.12, height: 0.025))
        let body = TextLine(text: "Gauntlet", box: CGRect(x: 0.46, y: 0.396, width: 0.08, height: 0.0125))
        let reading = read(line("Deft", x: 0.26), title, body, line("RISE", x: 0.74))
        XCTAssertEqual(names(reading), ["Deft", "RISE"])
    }

    /// Read whole, these three pickers each lose one title to the busy background ("RSE" for "RISE").
    /// The second look at the one slot reads it.
    func testSecondLookReadsATitleTheWholeFrameGarbled() async {
        let offers = [
            ["Dashing", "Dawnbringer's Resolve", "Deft"],
            ["Holy Snowball", "Homeguard", "Icathia's Fall"],
            ["RISE", "Ravenous Bind", "Recoil"],
        ]
        for offer in offers {
            let image = MockPicker.render(.picker(names: offer), size: CGSize(width: 1024, height: 768), scale: 1.5)
            let reading = await CardReader.read(image, matcher: matcher)
            XCTAssertEqual(names(reading), offer)
            XCTAssertEqual(reading?.cards.map(\.slot), [0, 1, 2])
        }
    }

    func testSecondLookIsOnlyForAnOpenPickerWithANamelessSlot() throws {
        let heading = TextLine(text: "Choose an Augment", box: CGRect(x: 0.4, y: 0.16, width: 0.2, height: 0.03))
        let two = [heading, line("Deft", x: 0.26), line("RSE", x: 0.5, confidence: 0.5), line("Recoil", x: 0.74)]
        XCTAssertEqual(CardReader.slotsToReadAgain(lines: two, found: CardReader.picker(in: two, matcher: matcher)), [1])
        let three = [heading, line("Deft", x: 0.26), line("RISE", x: 0.5), line("Recoil", x: 0.74)]
        XCTAssertEqual(CardReader.slotsToReadAgain(lines: three, found: CardReader.picker(in: three, matcher: matcher)), [])
        XCTAssertEqual(CardReader.slotsToReadAgain(lines: [heading], found: nil), [0, 1, 2], "cards still fading in")
        XCTAssertEqual(CardReader.slotsToReadAgain(lines: [line("Shop", x: 0.5)], found: nil), [], "not a picker")

        let bands = (0..<WexiSlots.count).map { CardReader.slotBand($0) }
        for (slot, centre) in WexiSlots.centres.enumerated() {
            XCTAssertTrue(bands[slot].contains(CGPoint(x: centre, y: WexiSlots.titleBand.midY)))
            XCTAssertEqual(WexiSlots.slot(forX: bands[slot].midX), slot)
        }
        XCTAssertEqual(bands[0].maxX, bands[1].minX)
        XCTAssertEqual(bands[1].maxX, bands[2].minX)
    }

    func testSecondLookReplacesOnlyItsSlotAndNeverLosesACard() throws {
        let heading = TextLine(text: "Choose an Augment", box: CGRect(x: 0.4, y: 0.16, width: 0.2, height: 0.03))
        let first = [heading, line("Deft", x: 0.26), line("RSE", x: 0.5, confidence: 0.5), line("Recoil", x: 0.74)]
        let found = CardReader.picker(in: first, matcher: matcher)

        let fixed = CardReader.replacing(first, slot: 1, with: [line("RISE", x: 0.5)])
        XCTAssertEqual(fixed.map(\.text).sorted(), ["Choose an Augment", "Deft", "RISE", "Recoil"])
        let again = CardReader.picker(in: fixed, matcher: matcher)
        XCTAssertTrue(CardReader.reads(again, moreThan: found))
        XCTAssertEqual(names(again?.reading), ["Deft", "RISE", "Recoil"])

        // A line cut off by the side of the band could be the start of a longer name.
        let band = CardReader.slotBand(1)
        let cut = TextLine(text: "Stats!", box: CGRect(x: band.minX, y: 0.37, width: 0.06, height: 0.025))
        XCTAssertEqual(CardReader.replacing(first, slot: 1, with: [cut]).map(\.text).sorted(), ["Choose an Augment", "Deft", "Recoil"])

        XCTAssertFalse(CardReader.reads(found, moreThan: found), "the same cards are not more")
        XCTAssertFalse(CardReader.reads(nil, moreThan: found))
        let swapped = CardReader.picker(in: [heading, line("RISE", x: 0.26), line("Deft", x: 0.5), line("Recoil", x: 0.74)], matcher: matcher)
        XCTAssertFalse(CardReader.reads(swapped, moreThan: found), "a card that changed slot was lost")
    }

    func testReadsWrappedAndLookalikeNames() async {
        let offers = [
            ["Stats on Stats on Stats!", "Stats on Stats!", "Stats!"],
            ["Upgrade Sword of Blossoming Dawn", "Transmute: Prismatic", "Transmute: Gold"],
            ["Jeweled Gauntlet", "I'm a Baby Kitty Where is Mama", "It's Critical"],
            ["Scoped Weapons", "Scopier Weapons", "Scopiest Weapons"],
        ]
        for offer in offers {
            let reading = await CardReader.read(MockPicker.render(names: offer, size: size), matcher: matcher)
            XCTAssertEqual(names(reading), offer)
            XCTAssertEqual(reading?.exactTriple, true)
        }
    }

    func testReadsShiftedLayoutsAndOtherSizes() async {
        for offset in [CGSize(width: 0.04, height: 0.05), CGSize(width: -0.04, height: -0.05), CGSize(width: 0.03, height: -0.06), CGSize(width: -0.03, height: 0.08)] {
            let image = MockPicker.render(.picker(names: offer), size: CGSize(width: 1440, height: 900), offset: offset)
            let reading = await CardReader.read(image, matcher: matcher)
            XCTAssertEqual(names(reading), offer, "\(offset)")
            XCTAssertEqual(reading?.cards.map(\.slot), [0, 1, 2], "\(offset)")
        }
    }

    func testScaleMultipliesPixelsAndKeepsLayout() async throws {
        let small = MockPicker.render(.picker(names: offer), size: CGSize(width: 1280, height: 720), scale: 1)
        let large = MockPicker.render(.picker(names: offer), size: CGSize(width: 1280, height: 720), scale: 2)
        XCTAssertEqual([small.width, small.height, large.width, large.height], [1280, 720, 2560, 1440])
        let first = await CardReader.read(small, matcher: matcher)
        let second = await CardReader.read(large, matcher: matcher)
        let a = try XCTUnwrap(first)
        let b = try XCTUnwrap(second)
        XCTAssertEqual(a.cards.map(\.augmentID), b.cards.map(\.augmentID))
        XCTAssertEqual(a.cards.map(\.box.midX), b.cards.map(\.box.midX), accuracy: 0.01)
        XCTAssertEqual(a.cards.map(\.box.midY), b.cards.map(\.box.midY), accuracy: 0.01)
    }

    func testNoPickerInAnImageWithoutCards() async {
        let empty = await CardReader.read(MockPicker.render(names: [], size: size), matcher: matcher)
        XCTAssertNil(empty)
        let unknown = await CardReader.read(MockPicker.render(names: ["Lorem Ipsum", "Dolor Sit", "Amet Elit"], size: size), matcher: matcher)
        XCTAssertNil(unknown)
    }

    func testDetailedReadingReportsStats() async {
        let image = MockPicker.render(.picker(names: ["Jeweled Gauntlet", "Deft", "Eureka"]), size: size)
        let detailed = await CardReader.readDetailed(image, matcher: matcher)
        XCTAssertEqual(names(detailed.reading), ["Jeweled Gauntlet", "Deft", "Eureka"])
        XCTAssertEqual(detailed.stats.matchedSlots, 3)
        XCTAssertEqual(detailed.stats.unreadableSlots, 0)
        XCTAssertTrue(detailed.stats.headingVisible)
        XCTAssertGreaterThanOrEqual(detailed.stats.lineCount, 4)
        XCTAssertGreaterThan(detailed.stats.durationMs, 0)
        XCTAssertEqual(detailed.stats.lowestSimilarity, 1)

        let negative = await CardReader.readDetailed(MockPicker.render(.combat, size: size), matcher: matcher)
        XCTAssertNil(negative.reading)
        XCTAssertEqual(negative.stats.matchedSlots, 0)
        XCTAssertNil(negative.stats.lowestSimilarity)
        XCTAssertGreaterThan(negative.stats.lineCount, 3)
    }

    func testCoveredTitleLeavesItsSlotEmpty() async throws {
        for hidden in 0..<3 {
            let read = await CardReader.read(MockPicker.render(.pickerUnreadable(names: offer, unreadable: hidden), size: size), matcher: matcher)
            let reading = try XCTUnwrap(read)
            var expected = offer
            expected.remove(at: hidden)
            XCTAssertEqual(names(reading), expected)
            XCTAssertEqual(reading.slots[hidden], .empty)
            XCTAssertEqual(reading.cards.map(\.slot), [0, 1, 2].filter { $0 != hidden })
            XCTAssertFalse(reading.exactTriple)
        }
    }

    func testUnknownTitleMarksItsSlotUnreadable() async throws {
        for garbled in 0..<3 {
            let read = await CardReader.read(MockPicker.render(.pickerGarbled(names: offer, garbled: garbled), size: size), matcher: matcher)
            let reading = try XCTUnwrap(read)
            XCTAssertEqual(reading.slots[garbled], .unreadable)
            XCTAssertEqual(reading.cards.count, 2)
            XCTAssertEqual(reading.unreadableSlots, 1)
        }
    }

    func testPickerWithoutAHeadingStillReads() async {
        let reading = await CardReader.read(MockPicker.render(.pickerWithoutHeading(names: offer), size: size), matcher: matcher)
        XCTAssertEqual(names(reading), offer)
        XCTAssertEqual(reading?.headingVisible, false)
    }

    func testFullRowNeedsThreeSeparatedTitlesAtOneHeight() {
        let row = [line("Deft", x: 0.26), line("Eureka", x: 0.50, y: 0.382), line("Recursion", x: 0.74, y: 0.378)]
        let reading = CardReader.reading(in: row.reversed(), matcher: matcher)
        XCTAssertEqual(names(reading), ["Deft", "Eureka", "Recursion"])
        XCTAssertEqual(reading?.exactTriple, true)
        XCTAssertEqual(names(read(row[0], row[2])), ["Deft", "Recursion"])
        XCTAssertEqual(read(row[0], row[2])?.cards.map(\.slot), [0, 2])
        XCTAssertEqual(read(row[0], row[2])?.exactTriple, false)

        XCTAssertNil(read())
        XCTAssertNil(read(row[0]))
        XCTAssertNil(read(line("Deft", x: 0.26), line("Deft", x: 0.50)))
        XCTAssertNil(read(line("Deft", x: 0.26, y: 0.30), line("Eureka", x: 0.50, y: 0.50)))
        XCTAssertNil(read(line("Deft", x: 0.05), line("Eureka", x: 0.95)))
        XCTAssertNil(read(line("Deft", x: 0.44, width: 0.04), line("Eureka", x: 0.52, width: 0.04)))
        XCTAssertNil(read(line("Deft", x: 0.26, y: 0.90), line("Eureka", x: 0.50, y: 0.90)))
        XCTAssertNil(read(line("Deft", x: 0.5, y: 0.3), line("Eureka", x: 0.5, y: 0.4), line("Recursion", x: 0.5, y: 0.5)))
    }

    func testHeadingAllowsASingleExactTitle() {
        let heading = line("Choose an Augment", x: 0.5, y: 0.17, width: 0.3)
        XCTAssertEqual(names(read(heading, line("Eureka", x: 0.50))), ["Eureka"])
        XCTAssertEqual(read(heading, line("Eureka", x: 0.50))?.headingVisible, true)
        XCTAssertNil(read(heading))
        XCTAssertNil(read(heading, line("Lorem", x: 0.5)))
        XCTAssertNil(read(line("We must choose an augment soon", x: 0.5, y: 0.9, width: 0.3), line("Eureka", x: 0.50)))
        for text in ["CHOOSE AN AUGMENT", "Select an Augment", "Choose your augment!"] {
            XCTAssertTrue(WexiSlots.isHeading(text, midY: 0.2), text)
        }
        XCTAssertFalse(WexiSlots.isHeading("Augments", midY: 0.2))
    }

    func testLowConfidenceLinesNeedAnExactName() {
        let others = [line("Eureka", x: 0.50), line("Recursion", x: 0.74)]
        XCTAssertEqual(names(read(line("Jeweled Gauntlet", x: 0.26, confidence: 0.5), others[0], others[1]))?.count, 3)
        XCTAssertEqual(names(read(line("Jeweled Gauntlet", x: 0.26, confidence: 0.4), others[0], others[1])), ["Eureka", "Recursion"])
        XCTAssertEqual(names(read(line("Jeweled Gauntle", x: 0.26, confidence: 0.9), others[0], others[1]))?.first, "Jeweled Gauntlet")
        XCTAssertEqual(names(read(line("Jeweled Gauntle", x: 0.26, confidence: 0.6), others[0], others[1])), ["Eureka", "Recursion"])
        XCTAssertEqual(read(line("Jeweled Gauntle", x: 0.26, confidence: 0.9), others[0], others[1])?.exactTriple, false)
        XCTAssertEqual(read(line("Jeweled Gauntle", x: 0.26, confidence: 0.6), others[0], others[1])?.slots[0], .unreadable)
    }

    func testFuzzyNamesFollowTheStricterOfBothRules() {
        let others = [line("Eureka", x: 0.50), line("Recursion", x: 0.74)]
        func first(_ text: String) -> String? {
            let reading = read(line(text, x: 0.26), others[0], others[1])
            return reading?.cards.first { $0.slot == 0 }.flatMap { store.augment(id: $0.augmentID)?.name }
        }
        XCTAssertEqual(first("B1unt Force"), "Blunt Force")
        XCTAssertEqual(matcher.match("B1unt F0rce")?.name, "Blunt Force")
        XCTAssertNil(first("B1unt F0rce"))
        XCTAssertEqual(matcher.match("Infemal Soul")?.name, "Infernal Soul")
        XCTAssertNil(first("Infemal Soul"))
        XCTAssertEqual(first("Courage of the Colosus"), "Courage of the Colossus")
        XCTAssertEqual(matcher.match("Courage of the Colosuss")?.name, "Courage of the Colossus")
        XCTAssertNil(first("Courage of the Colosuss"))
        XCTAssertEqual(matcher.match("Typhoan")?.name, "Typhoon")
        XCTAssertNil(first("Typhoan"))
        XCTAssertNil(first("Scope Weapons"))
        XCTAssertNil(first("Stats on Stats on"))
        XCTAssertNil(read(line("Jeweled Gauntle", x: 0.26), others[0]))
    }

    func testStrayWordsElsewhereDoNotJoinTheRow() {
        let reading = read(
            line("Recoil", x: 0.05, width: 0.04), line("Deft", x: 0.26), line("Eureka", x: 0.50),
            line("Terror", x: 0.5, y: 0.7), line("Gain attack speed", x: 0.26, y: 0.5, width: 0.15)
        )
        XCTAssertEqual(names(reading), ["Deft", "Eureka"])
        XCTAssertEqual(reading?.slots[2], .empty)
    }

    func testWrappedLinesJoinOnlyWithinOneColumn() {
        let reading = read(
            line("Stats on Stats", x: 0.26, y: 0.38), line("on Stats!", x: 0.26, y: 0.41, width: 0.08),
            line("Stats on Stats!", x: 0.50, y: 0.38), line("Gain some stats", x: 0.50, y: 0.50),
            line("Transmute:", x: 0.74, y: 0.38, width: 0.1), line("Prismatic", x: 0.74, y: 0.41, width: 0.09)
        )
        XCTAssertEqual(names(reading), ["Stats on Stats on Stats!", "Stats on Stats!", "Transmute: Prismatic"])
        XCTAssertEqual(reading?.exactTriple, true)
        XCTAssertEqual(reading?.unreadableSlots, 0)
    }

    func testThreeLineAndVerticallyCentredNames() {
        let three = read(
            line("Upgrade Sword", x: 0.26, y: 0.38), line("of Blossoming", x: 0.26, y: 0.41), line("Dawn", x: 0.26, y: 0.44, width: 0.04),
            line("Deft", x: 0.50)
        )
        XCTAssertEqual(names(three), ["Upgrade Sword of Blossoming Dawn", "Deft"])
        let centred = read(
            line("Stats on Stats", x: 0.26, y: 0.365), line("on Stats!", x: 0.26, y: 0.395, width: 0.08),
            line("Deft", x: 0.50), line("Eureka", x: 0.74)
        )
        XCTAssertEqual(names(centred), ["Stats on Stats on Stats!", "Deft", "Eureka"])
    }

    func testReadCardDerivesItsSlotFromTheBox() {
        func card(_ x: CGFloat) -> ReadCard { ReadCard(augmentID: "a", box: CGRect(x: x - 0.05, y: 0.4, width: 0.1, height: 0.03)) }
        XCTAssertEqual([0.13, 0.26, 0.379, 0.38, 0.5, 0.619, 0.62, 0.74, 0.88].map { card($0).slot }, [0, 0, 0, 1, 1, 1, 2, 2, 2])
        XCTAssertEqual(ReadCard(augmentID: "a", box: .zero, slot: 2).slot, 2)
        let reading = PickerReading(cards: [card(0.74), card(0.26)])
        XCTAssertEqual(reading.slots.map { $0 == .empty }, [false, true, false])
        XCTAssertFalse(reading.exactTriple)
    }
}

func XCTAssertEqual(_ a: [CGFloat], _ b: [CGFloat], accuracy: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.count, b.count, file: file, line: line)
    for (x, y) in zip(a, b) {
        XCTAssertEqual(x, y, accuracy: accuracy, file: file, line: line)
    }
}

extension CardReaderTests {
    func testFourCardsAndSingleRerollAt1080p() async throws {
        var titles = ["Eureka", "Mystic Punch", "Jeweled Gauntlet", "Recursion"]
        for first in ["Eureka", "Goliath"] {
            titles[0] = first
            let image = MockPicker.render(names: titles, size: size)
            XCTAssertEqual([image.width, image.height], [1920, 1080])
            let read = await CardReader.read(image, matcher: matcher)
            XCTAssertEqual(names(read), titles)
            XCTAssertEqual(read?.cards.map(\.slot), [0, 1, 2, 3])
        }
    }
}
