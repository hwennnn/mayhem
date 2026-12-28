import XCTest
@testable import Mayhem
@testable import MayhemCore

final class ReadinessTests: XCTestCase {
    private let content = ReadinessInput.Content(patch: "16.24", augments: 288, champions: 8, problems: 0)
    private let game = GameSnapshot(gameMode: "KIWI", gameTime: 30, championName: "Ahri", rawChampionName: "", level: 4, items: [])

    private func item(_ kind: ReadinessItem.Kind, _ input: ReadinessInput) -> ReadinessItem {
        Readiness.items(input).first { $0.kind == kind }!
    }

    func testListAlwaysHasTheSameSixRows() {
        XCTAssertEqual(Readiness.items(ReadinessInput()).map(\.kind), ReadinessItem.Kind.allCases)
    }

    func testContentRow() {
        XCTAssertEqual(item(.content, ReadinessInput(content: content)).state, .ok)
        XCTAssertEqual(item(.content, ReadinessInput(content: content)).detail, "Patch 16.24: 288 augments, 8 champions with notes.")
        XCTAssertEqual(item(.content, ReadinessInput()).state, .failed)
        var broken = content
        broken.problems = 2
        XCTAssertEqual(item(.content, ReadinessInput(content: broken)).state, .failed)
    }

    func testPermissionRowSaysARestartIsNeeded() {
        let missing = item(.permission, ReadinessInput(content: content, permission: .missing))
        XCTAssertEqual(missing.state, .failed)
        XCTAssertTrue(missing.detail.contains("quit and reopen Mayhem"))
        XCTAssertEqual(item(.permission, ReadinessInput(content: content, permission: .granted)).state, .ok)
    }

    func testLeagueStatusFromWhatIsRunning() {
        XCTAssertEqual(LeagueStatus.make(gameRunning: false, clientOpen: false, phase: .noGame, snapshot: nil), .notRunning)
        XCTAssertEqual(LeagueStatus.make(gameRunning: false, clientOpen: true, phase: .noGame, snapshot: nil), .clientOpen)
        XCTAssertEqual(LeagueStatus.make(gameRunning: true, clientOpen: true, phase: .noGame, snapshot: nil), .gameNotAnswering)
        XCTAssertEqual(LeagueStatus.make(gameRunning: true, clientOpen: true, phase: .loading, snapshot: nil), .loading)
        XCTAssertEqual(
            LeagueStatus.make(gameRunning: true, clientOpen: true, phase: .inGame, snapshot: game),
            .inGame(mode: "KIWI", level: 4, offersAugments: true)
        )
        XCTAssertEqual(
            LeagueStatus.make(gameRunning: true, clientOpen: false, phase: .picker, snapshot: game),
            .inGame(mode: "KIWI", level: 4, offersAugments: true)
        )
    }

    func testWaitingForLeagueIsNotAFailure() {
        for status in [LeagueStatus.notRunning, .clientOpen, .gameNotAnswering, .loading] {
            let row = item(.league, ReadinessInput(content: content, permission: .granted, league: status))
            XCTAssertEqual(row.state, .waiting, "\(status)")
        }
        XCTAssertEqual(item(.league, ReadinessInput(league: .notRunning)).detail, "Waiting for League.")
        let ready = ReadinessInput(content: content, permission: .granted, league: .notRunning, reader: .passed("Read 3 of 3 cards in 200 ms."))
        XCTAssertFalse(Readiness.hasFailure(Readiness.items(ready)))
    }

    func testInGameRowNamesModeAndLevel() {
        let row = item(.league, ReadinessInput(league: .inGame(mode: "KIWI", level: 7, offersAugments: true)))
        XCTAssertEqual(row.state, .ok)
        XCTAssertEqual(row.detail, "In game: mode KIWI, level 7.")
        let classic = item(.league, ReadinessInput(league: .inGame(mode: "CLASSIC", level: 2, offersAugments: false)))
        XCTAssertTrue(classic.detail.contains("no augments"))
    }

    func testTestRows() {
        XCTAssertEqual(item(.reader, ReadinessInput()).state, .notRun)
        XCTAssertEqual(item(.reader, ReadinessInput(reader: .running)).state, .notRun)
        XCTAssertEqual(item(.reader, ReadinessInput(reader: .passed("Read 3 of 3 cards in 180 ms."))).state, .ok)
        XCTAssertEqual(item(.reader, ReadinessInput(reader: .failed("Read 2 of 3 cards in 180 ms."))).state, .failed)
        XCTAssertEqual(item(.capture, ReadinessInput(capture: .unavailable("Needs a game window on screen."))).state, .notRun)
        XCTAssertEqual(item(.overlay, ReadinessInput(overlay: .failed("Showed 0 of 3 notes over the demo picker."))).state, .failed)
    }

    func testAnyFailedRowFailsTheSelfTest() {
        let good = ReadinessInput(content: content, permission: .granted, league: .clientOpen, capture: .unavailable("x"), reader: .passed("x"), overlay: .passed("x"))
        XCTAssertFalse(Readiness.hasFailure(Readiness.items(good)))
        var noPermission = good
        noPermission.permission = .missing
        XCTAssertTrue(Readiness.hasFailure(Readiness.items(noPermission)))
        var badReader = good
        badReader.reader = .failed("x")
        XCTAssertTrue(Readiness.hasFailure(Readiness.items(badReader)))
    }

    func testTextHasOneLabelledLinePerRow() {
        let text = Readiness.text(Readiness.items(ReadinessInput(content: content, permission: .missing)))
        let lines = text.split(separator: "\n")
        XCTAssertEqual(lines.count, 6)
        XCTAssertEqual(lines[0], "[ok] Notes: Patch 16.24: 288 augments, 8 champions with notes.")
        XCTAssertTrue(lines[1].hasPrefix("[FAILED] Screen Recording: Not granted."))
        XCTAssertEqual(lines[2], "[waiting] League: Waiting for League.")
        XCTAssertEqual(lines[4], "[not run] Card reader self-test: Not run yet.")
    }
}
