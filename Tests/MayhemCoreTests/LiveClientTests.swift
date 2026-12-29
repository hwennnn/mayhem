import CryptoKit
import XCTest
@testable import MayhemCore

final class LiveClientTests: XCTestCase {
    private func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil))
        return try Data(contentsOf: url)
    }

    func testParsesGameInProgress() throws {
        var expected = GameSnapshot(
            gameMode: "KIWI",
            gameTime: 412.75,
            championName: "Wukong",
            rawChampionName: "game_character_displayname_MonkeyKing",
            level: 7,
            items: ["Trinity Force", "Mercury's Treads"], itemIDs: [3078, 3111]
        )
        expected.localPlayerToken = "Paper Lantern#TEST".hashValue
        XCTAssertEqual(LiveClient.parse(try fixture("in_game.json")), .inGame(expected))
    }

    func testToleratesMissingFields() throws {
        XCTAssertEqual(LiveClient.parse(try fixture("missing_fields.json")), .inGame(GameSnapshot(
            gameMode: "", gameTime: 0, championName: "Sona", rawChampionName: "", level: 3, items: ["Boots"], itemIDs: [1001], unnumberedItems: ["Boots"]
        )))
    }

    func testSharedNameCannotSupplyAnotherPlayersChampionOrItems() throws {
        let rows = [
            ["riotId": "Twin#A", "riotIdGameName": "Twin", "championName": "Ahri", "items": [["displayName": "Boots"]]],
            ["riotId": "Twin#B", "riotIdGameName": "Twin", "championName": "Garen", "items": [["displayName": "Black Cleaver"]]],
        ] as [[String: Any]]
        func snapshot(_ tag: String?) throws -> GameSnapshot? {
            var active: [String: Any] = ["level": 7, "riotIdGameName": "Twin"]
            active["riotIdTagLine"] = tag
            let data = try JSONSerialization.data(withJSONObject: ["activePlayer": active, "allPlayers": rows])
            guard case let .inGame(game) = LiveClient.parse(data) else { return nil }
            return game
        }
        XCTAssertEqual(try snapshot("B")?.championName, "Garen")
        XCTAssertEqual(try snapshot("B")?.items, ["Black Cleaver"])
        XCTAssertEqual(try snapshot("C")?.championName, "")
        XCTAssertEqual(try snapshot(nil)?.items, [])
    }

    func testUnmatchedPlayerStillReportsLevel() {
        let data = Data(#"{"activePlayer":{"level":5,"riotId":"A#1"},"allPlayers":[{"riotId":"B#2","championName":"Ahri"}],"gameData":{"gameMode":"KIWI","gameTime":10}}"#.utf8)
        XCTAssertEqual(LiveClient.parse(data), .inGame(GameSnapshot(
            gameMode: "KIWI", gameTime: 10, championName: "", rawChampionName: "", level: 5, items: []
        )))
    }

    func testPartialOrMalformedDataMeansLoading() throws {
        XCTAssertEqual(LiveClient.parse(try fixture("partial.json")), .loading)
        XCTAssertEqual(LiveClient.parse(try fixture("not_ready.json")), .loading)
        XCTAssertEqual(LiveClient.parse(try fixture("garbage.txt")), .loading)
        XCTAssertEqual(LiveClient.parse(Data()), .loading)
        XCTAssertEqual(LiveClient.parse(Data("[1,2,3]".utf8)), .loading)
        XCTAssertEqual(LiveClient.parse(Data(#"{"activePlayer":"oops"}"#.utf8)), .loading)
        let truncated = try fixture("in_game.json").prefix(300)
        XCTAssertEqual(LiveClient.parse(Data(truncated)), .loading)
    }

    private func freePort() -> Int {
        let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        defer { close(socket) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { pointer in
                Darwin.bind(socket, pointer, length) == 0 && getsockname(socket, pointer, &length) == 0
            }
        }
        XCTAssertTrue(bound)
        return Int(UInt16(bigEndian: address.sin_port))
    }

    func testClosedPortMeansNoGame() async throws {
        let endpoint = try XCTUnwrap(LiveEndpoint(baseURL: try XCTUnwrap(URL(string: "https://127.0.0.1:\(freePort())"))))
        let result = await LiveClient.fetchDetailed(from: endpoint)
        XCTAssertEqual(result.state, .noGame)
        XCTAssertEqual(result.outcome, .refused)
        XCTAssertNil(result.trust)
        XCTAssertLessThan(result.latencyMs, 1500)
    }

    func testEndpointAcceptsOnlyLoopbackBaseURLs() throws {
        XCTAssertEqual(LiveEndpoint.game.url.absoluteString, "https://127.0.0.1:2999/liveclientdata/allgamedata")
        let accepted = ["https://127.0.0.1:2999": "https://127.0.0.1:2999", "http://127.0.0.1:8123/": "http://127.0.0.1:8123",
                        "http://localhost:4000": "http://localhost:4000", "HTTP://LOCALHOST:4000": "http://localhost:4000"]
        for (text, base) in accepted {
            let endpoint = LiveEndpoint(baseURL: try XCTUnwrap(URL(string: text)))
            XCTAssertEqual(endpoint?.url.absoluteString, base + "/liveclientdata/allgamedata", text)
        }
        XCTAssertEqual(LiveEndpoint(baseURL: try XCTUnwrap(URL(string: "https://127.0.0.1:2999"))), .game)
        let rejected = [
            "https://example.com:2999", "https://127.0.0.2:2999", "https://127.0.0.1", "http://localhost", "ftp://127.0.0.1:2999",
            "https://127.0.0.1.example.com:2999", "https://user:pass@127.0.0.1:2999", "https://127.0.0.1:2999/other/path",
            "https://127.0.0.1:2999?x=1", "https://[::1]:2999", "https://0.0.0.0:2999", "file:///tmp/x", "https://localhost.example.com:2999",
            "https://127.0.0.1@example.com:2999",
        ]
        for text in rejected {
            XCTAssertNil(URL(string: text).flatMap(LiveEndpoint.init(baseURL:)), text)
        }
    }

    func testResponsesMapToOutcomes() throws {
        let inGame = LiveClient.interpret(try fixture("in_game.json"), status: 200)
        XCTAssertEqual(inGame.1, .ok)
        XCTAssertNotEqual(inGame.0, .loading)
        XCTAssertTrue(LiveClient.interpret(try fixture("partial.json"), status: 200) == (.loading, .malformed))
        XCTAssertTrue(LiveClient.interpret(try fixture("garbage.txt"), status: 200) == (.loading, .malformed))
        XCTAssertTrue(LiveClient.interpret(try fixture("not_ready.json"), status: 404) == (.loading, .httpError(404)))
        XCTAssertTrue(LiveClient.interpret(try fixture("in_game.json"), status: 500) == (.loading, .httpError(500)))
        XCTAssertEqual(LiveClient.outcome(for: URLError(.cannotConnectToHost)), .refused)
        XCTAssertEqual(LiveClient.outcome(for: URLError(.timedOut)), .timeout)
        XCTAssertEqual(LiveClient.outcome(for: URLError(.secureConnectionFailed)), .transportError(-1200))
        XCTAssertEqual(LiveClient.outcome(for: CocoaError(.fileNoSuchFile)), .transportError(0))
    }

    func testTrustDecisionAppliesOnlyToLoopbackPort2999() {
        let trust = NSURLAuthenticationMethodServerTrust
        XCTAssertEqual(LoopbackTrust.decide(host: "127.0.0.1", port: 2999, method: trust, chainIsPinned: { true }), .pinned)
        XCTAssertEqual(LoopbackTrust.decide(host: "127.0.0.1", port: 2999, method: trust, chainIsPinned: { false }), .loopbackOnly)
        let others: [(String, Int, String)] = [
            ("127.0.0.1", 2998, trust), ("127.0.0.1", 443, trust), ("localhost", 2999, trust), ("example.com", 2999, trust),
            ("127.0.0.2", 2999, trust), ("::1", 2999, trust), ("127.0.0.1", 2999, NSURLAuthenticationMethodHTTPBasic),
        ]
        for (host, port, method) in others {
            for pinned in [true, false] {
                XCTAssertNil(LoopbackTrust.decide(host: host, port: port, method: method, chainIsPinned: { pinned }), "\(host):\(port)")
            }
        }
    }

    func testBundledRiotRootCertificateParses() throws {
        let root = try XCTUnwrap(LoopbackTrust.riotRoot)
        XCTAssertEqual(SecCertificateCopySubjectSummary(root) as String?, "LoL Game Engineering Certificate Authority")
        let digest = SHA256.hash(data: SecCertificateCopyData(root) as Data).map { String(format: "%02X", $0) }.joined()
        XCTAssertEqual(digest, "CA8C9D325B4CDC464C6C94A585C85E91EC23D40BA5BF3AE2822B951A4A504EA3")
    }
}
