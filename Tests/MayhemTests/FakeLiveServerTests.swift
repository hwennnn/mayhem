import XCTest
@testable import Mayhem
@testable import MayhemCore

final class FakeLiveServerTests: XCTestCase {
    func testPayloadIsReadByTheProductionParser() {
        let data = FakeGame.payload(champion: "Miss Fortune", level: 7, mode: "KIWI", gameTime: 321.5)
        var expected = GameSnapshot(
            gameMode: "KIWI", gameTime: 321.5, championName: "Miss Fortune",
            rawChampionName: "game_character_displayname_MissFortune", level: 7, items: []
        )
        expected.localPlayerToken = FakeGame.player.hashValue
        expected.spellEvidence = SpellEvidence(player: FakeGame.player, spells: [
            "summonerSpellOne": ["displayName": "Flash", "rawDisplayName": "GeneratedTip_SummonerSpell_SummonerFlash_DisplayName"],
            "summonerSpellTwo": ["displayName": "Heal", "rawDisplayName": "GeneratedTip_SummonerSpell_SummonerHeal_DisplayName"],
        ])
        XCTAssertNotNil(expected.spellEvidence)
        XCTAssertEqual(LiveClient.parse(data), .inGame(expected))
    }

    func testGameClockRunsOnFromItsStart() {
        let game = FakeGame(champion: "Ahri", level: 3, mode: "KIWI", baseTime: 100, startedAt: 50)
        guard case .inGame(let snapshot) = LiveClient.parse(game.payload(now: 62.5)) else {
            return XCTFail("expected a game")
        }
        XCTAssertEqual(snapshot.gameTime, 112.5)
        XCTAssertEqual(snapshot.level, 3)
    }

    func testAnswersAreWholeHTTPResponses() throws {
        XCTAssertNil(FakeAnswer.refuse.response(now: 0))
        XCTAssertNil(FakeAnswer.timeout.response(now: 0))

        let notFound = try XCTUnwrap(FakeAnswer.http(404).response(now: 0))
        XCTAssertTrue(String(decoding: notFound, as: UTF8.self).hasPrefix("HTTP/1.1 404 Error\r\n"))

        let malformed = try XCTUnwrap(FakeAnswer.malformed.response(now: 0))
        let text = String(decoding: malformed, as: UTF8.self)
        let body = try XCTUnwrap(text.components(separatedBy: "\r\n\r\n").last)
        XCTAssertTrue(text.hasPrefix("HTTP/1.1 200 OK\r\n"))
        XCTAssertTrue(text.contains("Content-Length: \(body.utf8.count)\r\n"))
        XCTAssertEqual(LiveClient.parse(Data(body.utf8)), .loading)
    }

    func testProductionClientTalksToTheServerOverLoopback() async throws {
        let server = FakeLiveServer()
        try server.start()
        defer { server.stop() }
        XCTAssertEqual(server.baseURL.host, "127.0.0.1")
        let endpoint = try XCTUnwrap(LiveEndpoint(baseURL: server.baseURL))

        let nothing = await LiveClient.fetchDetailed(from: endpoint)
        XCTAssertEqual(nothing.state, .noGame)
        XCTAssertEqual(nothing.outcome, .refused)

        try server.set(.game(FakeGame(champion: "Ahri", level: 3, mode: "KIWI", baseTime: 40, startedAt: 0)))
        let game = await LiveClient.fetchDetailed(from: endpoint)
        XCTAssertEqual(game.outcome, .ok)
        guard case .inGame(let snapshot) = game.state else { return XCTFail("expected a game") }
        XCTAssertEqual(snapshot.championName, "Ahri")
        XCTAssertEqual(snapshot.level, 3)
        XCTAssertNil(game.trust, "nothing is trusted on the rehearsal endpoint")

        try server.set(.http(404))
        let missing = await LiveClient.fetchDetailed(from: endpoint)
        XCTAssertEqual(missing.outcome, .httpError(404))
        XCTAssertEqual(missing.state, .loading)

        try server.set(.malformed)
        let broken = await LiveClient.fetchDetailed(from: endpoint)
        XCTAssertEqual(broken.outcome, .malformed)

        try server.set(.timeout)
        let slow = await LiveClient.fetchDetailed(from: endpoint)
        XCTAssertEqual(slow.outcome, .timeout)
        XCTAssertEqual(slow.state, .noGame)

        try server.set(.refuse)
        let gone = await LiveClient.fetchDetailed(from: endpoint)
        XCTAssertEqual(gone.outcome, .refused)

        try server.set(.game(FakeGame(champion: "Garen", level: 1, mode: "KIWI")))
        let next = await LiveClient.fetchDetailed(from: endpoint)
        guard case .inGame(let second) = next.state else { return XCTFail("expected a second game") }
        XCTAssertEqual(second.championName, "Garen")
    }
}
