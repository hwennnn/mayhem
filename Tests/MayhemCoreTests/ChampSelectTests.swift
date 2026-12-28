import XCTest
@testable import MayhemCore

final class ChampSelectTests: XCTestCase {
    private static let team = ["Ahri", "Miss Fortune", "Leona", "Kai'Sa", "Garen"]
    private static let bench = ["Lux", "Sona", "Brand", "Ziggs", "Jinx"]
    private static let sizes = [CGSize(width: 1280, height: 720), CGSize(width: 1600, height: 900), CGSize(width: 1920, height: 1080)]

    private var store: ContentStore!

    override func setUpWithError() throws {
        store = try ContentStore.bundled()
    }

    private func names(_ reading: ChampSelectReading?) -> [String] {
        (reading?.champions ?? []).map { id in store.champions.first { $0.id == id.championID }!.name }
    }

    private func line(_ text: String, x: CGFloat, y: CGFloat, confidence: Float = 1) -> TextLine {
        TextLine(text: text, box: CGRect(x: x, y: y, width: 0.1, height: 0.03), confidence: confidence)
    }

    func testReadsTeamAndBenchInScreenOrder() async throws {
        for size in Self.sizes {
            let image = MockLobby.render(.lobby(team: Self.team, bench: Self.bench), size: size)
            let reading = try await unwrapped(ChampSelectReader.read(image, store: store), "\(size)")
            let read = names(reading)
            XCTAssertEqual(Set(read), Set(Self.team + Self.bench), "\(size)")
            XCTAssertEqual(read.filter(Self.team.contains), Self.team, "\(size)")
            XCTAssertEqual(read.filter(Self.bench.contains), Self.bench, "\(size)")
            XCTAssertTrue(reading.benchVisible)
            for (earlier, later) in zip(reading.champions, reading.champions.dropFirst()) {
                let sameRow = abs(earlier.box.midY - later.box.midY) < ChampSelectReader.rowTolerance * 2
                XCTAssertTrue(sameRow ? earlier.box.midX < later.box.midX : earlier.box.midY < later.box.midY, "\(size)")
            }
        }
    }

    func testEmptyBenchStillCountsAsAMayhemLobby() async throws {
        let image = MockLobby.render(.lobby(team: Self.team, bench: []), size: Self.sizes[1])
        let reading = try await unwrapped(ChampSelectReader.read(image, store: store))
        XCTAssertEqual(names(reading), Self.team)
        XCTAssertTrue(reading.benchVisible)
    }

    func testLobbyWithoutABenchReportsNoBench() async throws {
        let image = MockLobby.render(.otherMode(team: Self.team), size: Self.sizes[1])
        let reading = try await unwrapped(ChampSelectReader.read(image, store: store))
        XCTAssertEqual(names(reading), Self.team)
        XCTAssertFalse(reading.benchVisible)
    }

    func testCountdownOverlayDoesNotHideTheLobby() async throws {
        let image = MockLobby.render(.countdown(team: Self.team, bench: Self.bench, seconds: 5), size: Self.sizes[2])
        let reading = try await unwrapped(ChampSelectReader.read(image, store: store))
        XCTAssertEqual(Set(names(reading)), Set(Self.team + Self.bench))
    }

    func testOtherScreensAreNotChampionSelect() async {
        let scenes: [CGImage] = [
            MockLobby.render(.clientPage(names: Self.team + Self.bench), size: Self.sizes[1]),
            MockPicker.render(.picker(names: ["Typhoon", "Big Brain", "Deft"]), size: Self.sizes[1]),
            MockPicker.render(.combat, size: Self.sizes[1]),
            MockPicker.render(.scoreboard(sentenceAugment: "Typhoon", stacked: ["Deft"]), size: Self.sizes[1]),
        ]
        for (index, image) in scenes.enumerated() {
            let reading = await ChampSelectReader.read(image, store: store)
            XCTAssertNil(reading, "\(index)")
        }
    }

    /// Line boxes as the real client gave them in an ARAM Mayhem lobby (2046x1150): the bench heading is
    /// set on two lines, team champions are in capitals, and the bench itself is pictures only.
    func testRealClientHeadingOnTwoLinesIsStillChampionSelect() {
        func real(_ text: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> TextLine {
            TextLine(text: text, box: CGRect(x: x, y: y, width: width, height: height))
        }
        let lines = [
            real("AVAILABLE", 0.193, 0.023, 0.057, 0.016), real("CHAMPIONS", 0.186, 0.041, 0.062, 0.016),
            real("ZED", 0.097, 0.165, 0.023, 0.018), real("Player One", 0.097, 0.191, 0.033, 0.016),
            real("Picking...", 0.097, 0.276, 0.047, 0.020), real("Player Two", 0.097, 0.297, 0.055, 0.016),
            real("NEEKO", 0.097, 0.498, 0.040, 0.023), real("Player Four", 0.097, 0.524, 0.063, 0.018),
            real("JANNA", 0.097, 0.609, 0.039, 0.019), real("Neeko", 0.480, 0.646, 0.039, 0.023),
            real("Picking...", 0.879, 0.165, 0.045, 0.018), real("Enemy 1", 0.884, 0.186, 0.041, 0.018),
            real("VIEW ABILITIES", 0.452, 0.868, 0.094, 0.021),
        ]
        let reading = ChampSelectReader.reading(in: lines, store: store)
        XCTAssertEqual(names(reading), ["Zed", "Neeko", "Janna"])
        XCTAssertEqual(reading?.benchVisible, true)

        // Two unrelated lines that only spell the heading when far apart are not a heading.
        let apart = [real("AVAILABLE", 0.193, 0.023, 0.057, 0.016), real("CHAMPIONS", 0.186, 0.3, 0.062, 0.016), real("ZED", 0.097, 0.5, 0.023, 0.018)]
        XCTAssertNil(ChampSelectReader.reading(in: apart, store: store))
        let aside = [real("AVAILABLE", 0.193, 0.023, 0.057, 0.016), real("CHAMPIONS", 0.6, 0.041, 0.062, 0.016), real("ZED", 0.097, 0.5, 0.023, 0.018)]
        XCTAssertNil(ChampSelectReader.reading(in: aside, store: store))
    }

    func testHeadingsComeFromDataAndGateEverything() {
        XCTAssertEqual(store.champSelectHeadings.map(\.text), ["Pick your champion", "Available Champions"])
        let champions = [line("Ahri", x: 0.03, y: 0.2), line("Jinx", x: 0.03, y: 0.33)]
        XCTAssertNil(ChampSelectReader.reading(in: champions, store: store))
        XCTAssertNil(ChampSelectReader.reading(in: champions + [line("PICK YOUR CHAMPION", x: 0.4, y: 0.03, confidence: 0.3)], store: store))
        let seen = ChampSelectReader.reading(in: champions + [line("PICK YOUR CHAMPION!", x: 0.4, y: 0.03)], store: store)
        XCTAssertEqual(seen?.champions.map(\.championID), ["Ahri", "Jinx"])
        XCTAssertEqual(seen?.benchVisible, false)
    }

    func testStrictMatchingAndOrdering() {
        let heading = line("Available Champions", x: 0.3, y: 0.14)
        let lines = [
            heading,
            line("Leona", x: 0.6, y: 0.5), line("Jinx", x: 0.3, y: 0.505), line("Ahri", x: 0.03, y: 0.2),
            line("Ahri", x: 0.5, y: 0.8), line("Ahr", x: 0.03, y: 0.6), line("Garem", x: 0.03, y: 0.7),
            line("Miss Fortune", x: 0.03, y: 0.33, confidence: 0.4), line("Paper Lantern", x: 0.03, y: 0.4),
            line("Tahm Kenhc", x: 0.7, y: 0.9, confidence: 0.6), line("Aurelion Sal", x: 0.03, y: 0.95, confidence: 0.9),
        ]
        let reading = ChampSelectReader.reading(in: lines, store: store)
        XCTAssertEqual(reading?.champions.map(\.championID), ["Ahri", "Jinx", "Leona", "AurelionSol"])
        XCTAssertEqual(reading?.benchVisible, true)
    }

    func testLobbyTrackerFollowsPicksAndSwaps() {
        var tracker = LobbyTracker()
        XCTAssertEqual(tracker.reading(nil), .init(phase: .idle, championIDs: [], benchVisible: false, changed: false))

        let first = tracker.reading(reading(["Ahri", "Jinx"], bench: true))
        XCTAssertEqual(first, .init(phase: .champSelect, championIDs: ["Ahri", "Jinx"], benchVisible: true, changed: true))
        XCTAssertFalse(tracker.reading(reading(["Ahri", "Jinx"], bench: true)).changed)

        let swapped = tracker.reading(reading(["Lux", "Jinx"], bench: true))
        XCTAssertEqual(swapped.championIDs, ["Lux", "Jinx"])
        XCTAssertTrue(swapped.changed)
        XCTAssertTrue(tracker.reading(reading(["Lux", "Jinx"], bench: false)).changed)
    }

    func testLobbyTrackerClearsOnCancelAfterTwoMisses() {
        var tracker = LobbyTracker()
        _ = tracker.reading(reading(["Ahri"]))
        let oneMiss = tracker.reading(nil)
        XCTAssertEqual(oneMiss.phase, .champSelect)
        XCTAssertEqual(oneMiss.championIDs, ["Ahri"])
        XCTAssertFalse(oneMiss.changed)

        XCTAssertEqual(tracker.reading(reading(["Ahri"])).championIDs, ["Ahri"])
        _ = tracker.reading(nil)
        XCTAssertEqual(tracker.reading(nil), .init(phase: .idle, championIDs: [], benchVisible: false, changed: true))
        XCTAssertFalse(tracker.reading(nil).changed)
    }

    func testLobbyTrackerHandsOverWhenTheGameAnswersAndNeverKeepsAStaleChampion() {
        var tracker = LobbyTracker()
        _ = tracker.reading(reading(["Ahri"], bench: true))
        XCTAssertFalse(tracker.liveClient(.noGame).changed)

        let handoff = tracker.liveClient(.loading)
        XCTAssertEqual(handoff, .init(phase: .handoff, championIDs: [], benchVisible: false, changed: true))
        XCTAssertEqual(tracker.reading(reading(["Jinx"])).phase, .handoff)
        XCTAssertEqual(tracker.reading(reading(["Jinx"])).championIDs, [])
        XCTAssertFalse(tracker.liveClient(.loading).changed)

        XCTAssertEqual(tracker.liveClient(.noGame), .init(phase: .idle, championIDs: [], benchVisible: false, changed: true))
        XCTAssertEqual(tracker.reading(reading(["Zed"])).championIDs, ["Zed"])
    }

    private func reading(_ ids: [String], bench: Bool = false) -> ChampSelectReading {
        ChampSelectReading(champions: ids.map { ReadChampion(championID: $0, box: .zero) }, benchVisible: bench)
    }

    private func unwrapped<T>(_ value: T?, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) throws -> T {
        try XCTUnwrap(value, message, file: file, line: line)
    }
}
