import XCTest
@testable import MayhemCore

/// The opt-in field trace: what it may hold, and that the diagnostics log never holds any of it.
final class FieldTraceTests: XCTestCase {
    private var matcher: NameMatcher!

    override func setUpWithError() throws {
        matcher = NameMatcher(augments: try ContentStore.bundled().augments)
    }

    private func line(_ text: String, x: CGFloat, y: CGFloat) -> TextLine {
        TextLine(text: text, box: CGRect(x: x - 0.06, y: y - 0.0125, width: 0.12, height: 0.025))
    }

    func testWithNoPickerOnlyTheTitleAreaIsKept() {
        let lines = [
            line("Some Name Tag", x: 0.5, y: 0.4),
            line("chat line near the bottom", x: 0.2, y: 0.7),
            line("scoreboard", x: 0.93, y: 0.1),
        ]
        let trace = CardReader.trace(lines: lines, found: CardReader.picker(in: lines, matcher: matcher), secondLooks: [])
        XCTAssertEqual(trace.lines.map(\.text), ["Some Name Tag"])
        XCTAssertTrue(trace.rowLines.isEmpty)
        XCTAssertEqual(trace.totalLines, 3)
        XCTAssertFalse(trace.headingVisible)
        XCTAssertTrue(trace.slots.isEmpty)
    }

    func testWithAPickerTheRowAreaAndEachColumnAreKept() {
        let lines = [
            line("Choose an Augment", x: 0.5, y: 0.17),
            line("Jeweled Gauntlet", x: 0.26, y: 0.38),
            line("Eurekq", x: 0.5, y: 0.38),
            line("Mystic Punch", x: 0.74, y: 0.38),
            line("card body text", x: 0.26, y: 0.65),
            line("outside the row", x: 0.5, y: 0.9),
        ]
        let trace = CardReader.trace(lines: lines, found: CardReader.picker(in: lines, matcher: matcher), secondLooks: [1])
        XCTAssertTrue(trace.headingVisible)
        XCTAssertEqual(trace.rowLines.map(\.text), ["Choose an Augment", "Jeweled Gauntlet", "Eurekq", "Mystic Punch", "card body text"])
        XCTAssertEqual(trace.slots.count, 3)
        XCTAssertEqual(trace.slots[1], "unreadable")
        XCTAssertEqual(trace.secondLooks, [1])
    }

    func testTheReaderHandsOverOneTracePerReading() async {
        let image = MockPicker.render(.picker(names: ["Jeweled Gauntlet", "Deft", "Eureka"]), size: CGSize(width: 1280, height: 720))
        let seen = Seen()
        let detailed = await CardReader.readDetailed(image, matcher: matcher, trace: { seen.add($0) })
        XCTAssertEqual(seen.all.count, 1)
        XCTAssertEqual(seen.all.first?.slots.count, 3)
        XCTAssertEqual(seen.all.first?.slots, detailed.reading?.cards.map(\.augmentID))
    }

    func testNewDiagnosticLinesHoldLabelsAndCountsOnly() {
        let log = DiagnosticsLog(launchDate: Date(timeIntervalSince1970: 1_800_000_000), clock: { 0 })
        log.record(.league(game: false, client: true))
        log.record(.lobby(.champSelect, champions: 7, bench: true))
        log.record(.lobby(.clientNotFront, champions: 0, bench: false))
        log.record(.cards(shown: [true, false, true], changed: [false, true, false]))
        log.record(.ocr(durationMs: 210, lines: 9, slots: 2, lowest: .exact, heading: true, unreadable: 1))
        let lines = log.report().split(separator: "\n").dropFirst(2).map(String.init)
        XCTAssertEqual(lines, [
            "+00000.000 league game=false client=true",
            "+00000.000 lobby champSelect champions=7 bench=true",
            "+00000.000 lobby clientNotFront champions=0 bench=false",
            "+00000.000 cards shown=101 changed=010",
            "+00000.000 ocr 210ms lines=9 slots=2 lowest=exact heading=true unreadable=1",
        ])
    }
}

private final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private var traces: [ReadTrace] = []

    func add(_ trace: ReadTrace) {
        lock.lock()
        traces.append(trace)
        lock.unlock()
    }

    var all: [ReadTrace] {
        lock.lock()
        defer { lock.unlock() }
        return traces
    }
}
