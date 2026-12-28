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
