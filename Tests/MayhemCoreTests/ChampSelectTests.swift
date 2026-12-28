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
