import XCTest
@testable import MayhemCore

final class ChampionTiersTests: XCTestCase {
    private final class World: @unchecked Sendable {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        var requests = 0
        var respond: @Sendable () throws -> (Data, Int) = { throw URLError(.timedOut) }
    }

    private var directory: URL!
    private var file: URL!
    private var world: World!
    private var names: [String: String] = [:]

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("mayhem-tiers-\(UUID().uuidString)")
        file = directory.appendingPathComponent("tiers.json")
        world = World()
        names = Dictionary(uniqueKeysWithValues: try ContentStore.bundled().champions.map { ($0.id, $0.name) })
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeTiers(patch: String = "16.24") -> ChampionTiers {
        let world = world!
        return ChampionTiers(patch: patch, champions: names, cacheFile: file, loader: { url in
            world.requests += 1
            XCTAssertEqual(url.absoluteString, "https://arammeta.com/api/tier-list.json")
            let (data, status) = try world.respond()
            return (data, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }, now: { world.now })
    }

    /// Made-up rates: none of these numbers come from the real file.
    private func payload(patch: String = "16.24", rates: [String: Double] = [:], drop: Int = 0, extra: [String: Any] = [:]) -> Data {
        var champs: [String: Any] = [:]
        for (index, id) in names.keys.sorted().dropLast(drop).enumerated() {
            champs[String(index + 1)] = [
                "alias": id, "name_en": names[id]!, "wr": rates[id] ?? 0.47, "rawWr": 0.4712, "g": 12345,
                "top": ["kGold": [["id": 1, "g": 99, "wr": 0.6111, "pick": 0.0123]]],
            ] as [String: Any]
        }
        var root: [String: Any] = ["patch_prefix": patch, "champs": champs, "ddv": "16.24.1", "min_games_per_pair": 777]
        root.merge(extra) { $1 }
        return try! JSONSerialization.data(withJSONObject: root)
    }

    func testLabelsFollowThePublishedThresholds() async {
        let rates = ["Ahri": 0.55, "Brand": 0.5499, "Garen": 0.52, "Jinx": 0.5199, "Leona": 0.50, "Sona": 0.4999, "Yasuo": 0.48, "Zed": 0.4799, "Lux": 0.46, "Vi": 0.4599, "Ashe": 0.31, "Ziggs": 0.69]
        let data = payload(rates: rates)
        world.respond = { (data, 200) }
        let tiers = makeTiers()
        XCTAssertEqual(tiers.label(for: "Ahri"), .unranked)
        XCTAssertNil(tiers.patch)
        await tiers.refreshIfNeeded()
        XCTAssertEqual(tiers.patch, "16.24")
        let expected: [String: TierLabel] = ["Ahri": .op, "Brand": .t1, "Garen": .t1, "Jinx": .t2, "Leona": .t2, "Sona": .t3, "Yasuo": .t3, "Zed": .t4, "Lux": .t4, "Vi": .t5, "Ashe": .t5, "Ziggs": .op, "Annie": .t4]
        for (id, label) in expected {
            XCTAssertEqual(tiers.label(for: id), label, id)
        }
        XCTAssertEqual(tiers.label(for: "Nobody"), .unranked)
        XCTAssertEqual(TierLabel.allCases.map(\.rawValue), ["OP", "T1", "T2", "T3", "T4", "T5", "Unranked"])
    }

    func testOneFetchPerPatchAndTheCacheIsReused() async {
        let data = payload(rates: ["Ahri": 0.56])
        world.respond = { (data, 200) }
        let first = makeTiers()
        await first.refreshIfNeeded()
        await first.refreshIfNeeded()
        world.now += 30 * 24 * 3600
        await first.refreshIfNeeded()
        XCTAssertEqual(world.requests, 1)

        world.respond = { throw URLError(.notConnectedToInternet) }
        let second = makeTiers()
        XCTAssertEqual(second.label(for: "Ahri"), .op)
        await second.refreshIfNeeded()
        XCTAssertEqual(world.requests, 1)
    }

    func testOnlyLabelsReachTheCacheFile() async throws {
        let data = payload(rates: ["Ahri": 0.5678, "Jinx": 0.4321])
        world.respond = { (data, 200) }
        await makeTiers().refreshIfNeeded()
        let text = try String(contentsOf: file, encoding: .utf8)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        XCTAssertEqual(Set(root.keys), ["patch", "fetchedAt", "labels"])
        XCTAssertEqual(root["patch"] as? String, "16.24")
        let labels = try XCTUnwrap(root["labels"] as? [String: String])
        XCTAssertEqual(labels.count, names.count)
        XCTAssertTrue(Set(labels.values).isSubset(of: ["OP", "T1", "T2", "T3", "T4", "T5"]))
        for secret in ["0.5", "0.4", "5678", "4321", "4712", "12345", "777", "wr", "\"g\"", "pick", "rawWr", "6111"] {
            XCTAssertFalse(text.contains(secret), secret)
        }
        XCTAssertNil(text.replacingOccurrences(of: "\"patch\":\"16.24\"", with: "").range(of: #"\d\.\d"#, options: .regularExpression))
    }

    func testWrongPatchInThePayloadOrCacheMeansUnranked() async throws {
        let other = payload(patch: "16.23", rates: ["Ahri": 0.56])
        world.respond = { (other, 200) }
        let stale = makeTiers()
        await stale.refreshIfNeeded()
        XCTAssertEqual(stale.label(for: "Ahri"), .unranked)
        XCTAssertNil(stale.patch)

        try FileManager.default.removeItem(at: file)
        let current = payload(rates: ["Ahri": 0.56])
        world.respond = { (current, 200) }
        await makeTiers().refreshIfNeeded()
        XCTAssertEqual(makeTiers().label(for: "Ahri"), .op)

        let next = makeTiers(patch: "16.25")
        XCTAssertEqual(next.label(for: "Ahri"), .unranked)
        XCTAssertNil(next.patch)
        let requests = world.requests
        await next.refreshIfNeeded()
        XCTAssertEqual(world.requests, requests + 1)
        XCTAssertEqual(next.label(for: "Ahri"), .unranked)
    }

    func testInvalidPayloadsMeanUnranked() async throws {
        let payloads: [(Data, Int)] = [
            (Data("not json".utf8), 200), (Data("[]".utf8), 200), (Data(#"{"patch_prefix":"16.24"}"#.utf8), 200),
            (payload(drop: 100), 200), (payload(rates: ["Ahri": 0.75]), 200), (payload(rates: ["Ahri": 0.2]), 200),
            (payload(rates: ["Ahri": 55.0]), 200), (payload(), 500), (payload(), 404),
            (payload(extra: ["champs": ["1": ["alias": "Ahri"]]]), 200), (payload(extra: ["patch_prefix": 16.24]), 200),
        ]
        for (index, response) in payloads.enumerated() {
            try? FileManager.default.removeItem(at: file)
            world.respond = { response }
            let tiers = makeTiers()
            await tiers.refreshIfNeeded()
            XCTAssertEqual(tiers.label(for: "Ahri"), .unranked, "\(index)")
            XCTAssertEqual(tiers.label(for: "Jinx"), .unranked, "\(index)")
            XCTAssertNil(tiers.patch, "\(index)")
            let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
            XCTAssertEqual((root["labels"] as? [String: String])?.count, 0, "\(index)")
        }
    }

    func testFailedFetchIsRetriedNoSoonerThanTwelveHours() async {
        let first = makeTiers()
        await first.refreshIfNeeded()
        XCTAssertEqual(world.requests, 1)
        world.now += 11 * 3600 + 59 * 60
        await first.refreshIfNeeded()
        await makeTiers().refreshIfNeeded()
        XCTAssertEqual(world.requests, 1)

        world.now += 60
        let data = payload(rates: ["Ahri": 0.56])
        world.respond = { (data, 200) }
        await makeTiers().refreshIfNeeded()
        XCTAssertEqual(world.requests, 2)
        XCTAssertEqual(makeTiers().label(for: "Ahri"), .op)
        world.now += 13 * 3600
        await makeTiers().refreshIfNeeded()
        XCTAssertEqual(world.requests, 2)
    }

    func testLinksAndAttribution() {
        let tiers = makeTiers()
        XCTAssertEqual(ChampionTiers.attribution, "Data: AramMeta")
        XCTAssertEqual(ChampionTiers.siteURL.absoluteString, "https://arammeta.com/en/?ref=mayhem")
        XCTAssertEqual(tiers.championURL(for: "Ahri").absoluteString, "https://arammeta.com/en/champions/ahri/?ref=mayhem")
        XCTAssertEqual(tiers.championURL(for: "Kaisa").absoluteString, "https://arammeta.com/en/champions/kaisa/?ref=mayhem")
        XCTAssertEqual(tiers.championURL(for: "DrMundo").absoluteString, "https://arammeta.com/en/champions/drmundo/?ref=mayhem")
        for unsure in ["MonkeyKing", "Nunu", "Renata", "Nobody", "../x"] {
            XCTAssertEqual(tiers.championURL(for: unsure), ChampionTiers.siteURL, unsure)
        }
    }
}
