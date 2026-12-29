import XCTest
@testable import MayhemCore

final class AugmentTiersTests: XCTestCase {
    private let ours: [(id: String, name: String)] = (0..<40).map { ("Aug\($0)", "Augment \($0)") }

    private func listPayload(patch: String = "16.24") -> Data {
        var augs: [String: Any] = [:]
        for index in 0..<40 { augs[String(1000 + index)] = ["name_en": "Augment \(index)", "name": "x"] }
        return try! JSONSerialization.data(withJSONObject: ["patch_prefix": patch, "augs": augs])
    }

    /// Forty augments spread evenly around the champion's average, each with many games.
    private func poolPayload(games: Int = 20_000) -> Data {
        let pool: [[String: Any]] = (0..<40).map { ["id": 1000 + $0, "g": games, "wr": 0.40 + Double($0) * 0.005, "pick": 0.02] }
        return try! JSONSerialization.data(withJSONObject: ["poolAugments": pool])
    }

    private func directory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("mayhem-augment-tiers-\(UUID().uuidString)")
    }

    private func response(_ url: URL, status: Int = 200) -> URLResponse {
        HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
    }

    private var oursByName: [String: [String]] {
        Dictionary(grouping: ours, by: { NameMatcher.normalise($0.name) }).mapValues { $0.map(\.id) }
    }

    func testLettersFollowTheDistanceFromTheChampionsOwnAverage() throws {
        let names = try XCTUnwrap(AugmentTiers.names(in: listPayload(), patch: "16.24"))
        let grades = try XCTUnwrap(AugmentTiers.grades(in: poolPayload(), names: names, ours: oursByName))
        XCTAssertEqual(grades.count, 40)
        XCTAssertEqual(grades["Aug39"]?.grade, .s)
        XCTAssertEqual(grades["Aug39"]?.order, 1)
        XCTAssertEqual(grades["Aug0"]?.grade, .d)
        XCTAssertEqual(grades["Aug0"]?.order, 40)
        XCTAssertEqual(grades["Aug20"]?.grade, .b, "at the average")
        XCTAssertEqual(Set(grades.values.map(\.grade)), Set(AugmentGrade.allCases))
        XCTAssertEqual(Set(grades.values.map(\.order)).count, 40, "every position is used once")
    }

    func testFewGamesPullALetterTowardTheMiddle() throws {
        let names = try XCTUnwrap(AugmentTiers.names(in: listPayload(), patch: "16.24"))
        let thin = try XCTUnwrap(AugmentTiers.grades(in: poolPayload(games: 100), names: names, ours: oursByName))
        XCTAssertEqual(Set(thin.values.map(\.grade)), [.b], "a hundred games prove nothing")
    }

    func testNothingButLettersAndPositionsIsKept() async throws {
        let folder = directory()
        let list = listPayload()
        let pool = poolPayload()
        let tiers = AugmentTiers(patch: "16.24", augments: ours, directory: folder, loader: { url in
            (url == ChampionTiers.source ? list : pool, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        })
        XCTAssertTrue(tiers.grades(championKey: 59).isEmpty)
        await tiers.refresh(championKey: 59)
        XCTAssertEqual(tiers.grades(championKey: 59)["Aug39"], AugmentRating(grade: .s, order: 1))
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            let text = try String(contentsOf: file, encoding: .utf8)
            XCTAssertFalse(text.contains("0."), "\(file.lastPathComponent) holds a rate")
            XCTAssertFalse(text.contains("wr"), file.lastPathComponent)
            XCTAssertFalse(text.contains("20000"), "\(file.lastPathComponent) holds a game count")
        }
        // A second instance reads the cache and never asks the network.
        let offline = AugmentTiers(patch: "16.24", augments: ours, directory: folder, loader: { _ in throw URLError(.notConnectedToInternet) })
        await offline.refresh(championKey: 59)
        XCTAssertEqual(offline.grades(championKey: 59).count, 40)
    }

    func testFailedPathUpgradePreservesCurrentPatchLettersAndCanRetry() async throws {
        let folder = directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let clock = Clock()
        let rating = AugmentRating(grade: .a, order: 2)
        let old = AugmentTiers.GradeCache(patch: "16.24", fetchedAt: clock.now,
                                          grades: ["Aug0": rating], paths: nil)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(old).write(to: folder.appendingPathComponent("augments-59.json"))
        clock.advance(AugmentTiers.retryInterval + 1)
        let counter = Counter()
        let tiers = AugmentTiers(patch: "16.24", augments: ours, directory: folder, loader: { url in
            await counter.add(url)
            throw URLError(.timedOut)
        }, now: { clock.now })
        await tiers.refresh(championKey: 59)
        XCTAssertEqual(tiers.grades(championKey: 59)["Aug0"], rating)
        await tiers.refresh(championKey: 59)
        clock.advance(AugmentTiers.retryInterval + 1)
        await tiers.refresh(championKey: 59)
        let requests = await counter.urls
        XCTAssertEqual(requests.count, 2)
        let offline = AugmentTiers(patch: "16.24", augments: ours, directory: folder)
        XCTAssertEqual(offline.grades(championKey: 59)["Aug0"], rating)
    }

    func testOneRequestPerChampionAndAFailedTryWaits() async throws {
        let counter = Counter()
        let list = listPayload()
        let clock = Clock()
        let tiers = AugmentTiers(patch: "16.24", augments: ours, directory: directory(), loader: { url in
            await counter.add(url)
            if url == ChampionTiers.source { return (list, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!) }
            throw URLError(.timedOut)
        }, now: { clock.now })
        await tiers.refresh(championKey: 59)
        await tiers.refresh(championKey: 59)
        let first = await counter.urls
        XCTAssertEqual(first, [ChampionTiers.source, AugmentTiers.championSource(key: 59)])
        XCTAssertTrue(tiers.grades(championKey: 59).isEmpty)
        clock.advance(AugmentTiers.retryInterval + 1)
        await tiers.refresh(championKey: 59)
        let second = await counter.urls
        XCTAssertEqual(second.count, 4, "revalidate the patch before retrying an unversioned detail")
    }

    func testBudgetSurvivesRestartAndOldNamesCannotValidateNewPatch() async throws {
        let folder = directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let counter = Counter()
        let pool = poolPayload()
        for key in 1...6 {
            let list = listPayload(patch: key == 1 ? "16.24" : "16.25")
            let tiers = AugmentTiers(patch: "16.24", augments: ours, directory: folder, loader: { url in
                await counter.add(url)
                return (url == ChampionTiers.source ? list : pool,
                        HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            })
            await tiers.refresh(championKey: key)
            XCTAssertFalse(tiers.grades(championKey: 1).isEmpty)
            if key > 1 { XCTAssertTrue(tiers.grades(championKey: key).isEmpty) }
        }
        let urls = await counter.urls
        XCTAssertEqual(urls.count, 4)
        XCTAssertEqual(urls.filter { $0 != ChampionTiers.source }.count, 1)
    }

    func testAnotherPatchOrABrokenPayloadGivesNoLetters() throws {
        XCTAssertNil(AugmentTiers.names(in: listPayload(patch: "16.23"), patch: "16.24"))
        let names = try XCTUnwrap(AugmentTiers.names(in: listPayload(), patch: "16.24"))
        XCTAssertNil(AugmentTiers.grades(in: Data("{}".utf8), names: names, ours: oursByName))
        let odd: [[String: Any]] = (0..<40).map { ["id": 1000 + $0, "g": 5000, "wr": 0.95] }
        let payload = try JSONSerialization.data(withJSONObject: ["poolAugments": odd])
        XCTAssertNil(AugmentTiers.grades(in: payload, names: names, ours: oursByName), "an implausible rate rejects the whole pool")
    }

    /// A card the champion's own data lacks still gets a letter: the augment's standing across every champion.
    func testOverallLettersComeFromTheListAndAreCached() async throws {
        var augs: [String: Any] = [:]
        for index in 0..<40 { augs[String(1000 + index)] = ["name_en": "Augment \(index)", "lift": -0.05 + Double(index) * 0.0025, "wr": 0.5, "g": 9999] }
        let list = try JSONSerialization.data(withJSONObject: ["patch_prefix": "16.24", "augs": augs])
        let overall = AugmentTiers.overall(in: list, ours: oursByName)
        XCTAssertEqual(overall["Aug39"], AugmentRating(grade: .s, order: 1))
        XCTAssertEqual(overall["Aug0"]?.grade, .d)
        XCTAssertEqual(overall["Aug20"]?.grade, .b)

        let folder = directory()
        let pool = poolPayload()
        let tiers = AugmentTiers(patch: "16.24", augments: ours, directory: folder, loader: { url in
            (url == ChampionTiers.source ? list : pool, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        })
        XCTAssertTrue(tiers.overallGrades().isEmpty)
        await tiers.refresh(championKey: 59)
        XCTAssertEqual(tiers.overallGrades().count, 40)
        let text = try String(contentsOf: folder.appendingPathComponent("augment-names.json"), encoding: .utf8)
        XCTAssertFalse(text.contains("0.0"), "no rate or lift is kept")
        let later = AugmentTiers(patch: "16.24", augments: ours, directory: folder, loader: { _ in throw URLError(.notConnectedToInternet) })
        XCTAssertEqual(later.overallGrades()["Aug39"]?.grade, .s)
    }

    func testBundledAugmentNamesAreUniqueEnoughToMatch() throws {
        let store = try ContentStore.bundled()
        XCTAssertNotNil(store.champion(named: "Jarvan IV")?.key)
        XCTAssertEqual(AugmentTiers.championSource(key: 59).absoluteString, "https://arammeta.com/api/champions/59.json")
    }
}

private actor Counter {
    var urls: [URL] = []
    func add(_ url: URL) { urls.append(url) }
}

private final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var value = Date(timeIntervalSince1970: 1_800_000_000)
    var now: Date { lock.lock(); defer { lock.unlock() }; return value }
    func advance(_ seconds: TimeInterval) { lock.lock(); value += seconds; lock.unlock() }
}

final class ItemPathTests: XCTestCase {
    private let lut: [String: String] = ["1": "Hubris", "2": "The Collector", "3": "Infinity Edge", "4": "Axiom Arc", "5": "Serpent's Fang", "6": "Heartsteel", "7": "Warmog's Armor", "8": "Spirit Visage"]

    private func payload() -> Data {
        let groups: [[String: Any]] = [
            ["name_en": "Lethality / Crit", "core": [["id": 1], ["id": 2]], "options": [
                ["id": 4, "lcb": 0.006], ["id": 3, "lcb": 0.014], ["id": 5, "lcb": -0.03], ["id": 99, "lcb": 0.5],
            ]],
            ["name_en": "Tank", "core": [["id": 6], ["id": 7]], "options": [["id": 8, "lcb": 0.03]]],
            ["name_en": "Best tier", "core": [["id": 6]], "options": []],
        ]
        return try! JSONSerialization.data(withJSONObject: ["itemClusters": ["groups": groups]])
    }

    func testPathsKeepNamesOnlyBestFirstAndDropPoorOrUnknownItems() {
        let paths = AugmentTiers.paths(in: payload(), items: lut)
        XCTAssertEqual(paths, [
            ItemPath(name: "Lethality / Crit", core: ["Hubris", "The Collector"], options: ["Infinity Edge", "Axiom Arc"]),
            ItemPath(name: "Tank", core: ["Heartsteel", "Warmog's Armor"], options: ["Spirit Visage"]),
        ], "a group whose name reads as ranking is dropped")
        XCTAssertEqual(AugmentTiers.paths(in: Data("{}".utf8), items: lut), [])
    }

    func testCompletedRowsDoNotCrowdOutAlternativesOrDoubleCountAliases() {
        let paths = [
            ItemPath(name: "Done", core: ["Boots", "Hubris"], options: []),
            ItemPath(name: "Crit", core: ["The Collector"], options: ["Collector", "Infinity Edge", "Infinity Edge"]),
        ]
        let next = ItemPath.next(paths, owned: ["Boots", "Hubris", "Collector"], limit: 1)
        XCTAssertEqual(next.first?.items, ["Infinity Edge"])
        XCTAssertEqual(next.first?.reason, "You own 1. Buy next:")
    }

    func testThePathThePlayerHasBoughtIntoComesFirstAndListsWhatIsMissing() {
        let paths = AugmentTiers.paths(in: payload(), items: lut)
        let fresh = ItemPath.next(paths, owned: [], limit: 3)
        XCTAssertEqual(fresh.map(\.name), ["Lethality / Crit", "Tank"])
        XCTAssertEqual(fresh[0].items, ["Hubris", "The Collector", "Infinity Edge", "Axiom Arc"])
        XCTAssertEqual(fresh[0].reason, "Common on this champion.")

        let tank = ItemPath.next(paths, owned: ["Spirit Visage", "Boots"], limit: 3)
        XCTAssertEqual(tank.map(\.name), ["Tank", "Lethality / Crit"])
        XCTAssertEqual(tank[0].items, ["Heartsteel", "Warmog's Armor"])
        XCTAssertEqual(tank[0].reason, "You own 1. Buy next:")

        let crit = ItemPath.next(paths, owned: ["Infinity Edge", "the collector"], limit: 1)
        XCTAssertEqual(crit.map(\.items), [["Hubris", "Axiom Arc"]])
        XCTAssertEqual(ItemPath.next(paths, owned: ["Heartsteel", "Warmog's Armor", "Spirit Visage"], limit: 3).map(\.name), ["Lethality / Crit"], "a finished path is not shown")
    }

}

extension AugmentTiersTests {
    func testRejectsWrongPatchAndWrongChampionDetail() async throws {
        let list = listPayload()
        for overrides in [["patch_prefix": "16.23"], ["championId": "103"]] {
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: poolPayload()) as? [String: Any])
            for (key, value) in overrides { object[key] = value }
            let detail = try JSONSerialization.data(withJSONObject: object)
            let folder = directory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let tiers = AugmentTiers(patch: "16.24", augments: ours, directory: folder, loader: { url in
                let data = url == ChampionTiers.source ? list : detail
                return (data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            })
            await tiers.refresh(championKey: 59)
            XCTAssertTrue(tiers.grades(championKey: 59).isEmpty)
        }
    }

    func testFractionalOrDuplicateIdentityCannotOverwriteAnotherGrade() throws {
        let names = try XCTUnwrap(AugmentTiers.names(in: listPayload(), patch: "16.24"))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: poolPayload()) as? [String: Any])
        for replacement in [1000.5, 1000.0] {
            var rows = try XCTUnwrap(root["poolAugments"] as? [[String: Any]])
            rows[39]["id"] = replacement
            let data = try JSONSerialization.data(withJSONObject: ["poolAugments": rows])
            XCTAssertNil(AugmentTiers.grades(in: data, names: names, ours: oursByName))
        }
    }

    func testPublishedPairMinimumExcludesTinyRowsAndPreservesEligibleGrades() async throws {
        let folder = directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        var shared = try XCTUnwrap(JSONSerialization.jsonObject(with: listPayload()) as? [String: Any])
        shared["min_games_per_pair"] = 15
        let list = try JSONSerialization.data(withJSONObject: shared)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: poolPayload()) as? [String: Any])
        var rows = try XCTUnwrap(root["poolAugments"] as? [[String: Any]])
        rows[39]["g"] = 1
        rows[38]["g"] = 15
        let detail = try JSONSerialization.data(withJSONObject: ["poolAugments": Array(rows.reversed())])
        let tiers = AugmentTiers(patch: "16.24", augments: ours, directory: folder, loader: { url in
            let data = url == ChampionTiers.source ? list : detail
            return (data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        })
        await tiers.refresh(championKey: 59)
        let result = tiers.grades(championKey: 59)
        XCTAssertNil(result["Aug39"])
        XCTAssertEqual(result["Aug38"]?.grade, .b)
        XCTAssertEqual(result.count, 39)
    }
}
