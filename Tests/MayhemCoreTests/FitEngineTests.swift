import XCTest
@testable import MayhemCore

final class FitEngineTests: XCTestCase {
    func testFrozenRelativeOrder() throws {
        let store = try ContentStore.bundled()
        let engine = FitEngine(store: store)
        XCTAssertTrue(engine.available)
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/fit.tsv", withExtension: nil))
        var holdout = false
        var totals = [0, 0], neutral = [0, 0], correct = [0, 0], falsePositives = [0, 0]
        for line in try String(contentsOf: url, encoding: .utf8).components(separatedBy: .newlines) {
            if line == "# Holdout" { holdout = true }
            if line.hasPrefix("#") || line.isEmpty { continue }
            let fields = line.components(separatedBy: "|")
            guard fields.count == 5 else { return XCTFail(line) }
            let candidates = Array(fields[1...2]) + ["ARAM_Flashy"]
            let input = fields[3]
            let prior = input.hasPrefix("+")
            let index = holdout ? 1 : 0
            func spread(_ changed: Bool) throws -> Int {
                let values = engine.scores(champion: fields[0], candidates: candidates,
                                           items: changed && !prior ? [input] : [],
                                           confirmed: changed && prior ? [String(input.dropFirst())] : [])
                if fields[0] == "Unknown" { XCTAssertTrue(values.isEmpty); return 0 }
                XCTAssertEqual(values.count, 3, line)
                return try XCTUnwrap(values[fields[1]]).value - XCTUnwrap(values[fields[2]]).value
            }
            let delta = try spread(true) - spread(false)
            let actual = delta == 0 ? "=" : (delta > 0 ? "+" : "-")
            totals[index] += 1
            if fields[4] == "=" {
                neutral[index] += 1
                if delta != 0 { falsePositives[index] += 1 }
            }
            if actual == fields[4] { correct[index] += 1 }
            XCTAssertEqual(actual, fields[4], line)
        }
        XCTAssertEqual(totals, [27, 10])
        print("Fit pairs development/holdout: total \(totals), invariant baseline \(neutral), correct \(correct), false movements \(falsePositives)")
    }

    func testFullMatrixAndTiming() throws {
        let store = try ContentStore.bundled()
        let start = DispatchTime.now().uptimeNanoseconds
        let engine = FitEngine(store: store)
        let cold = DispatchTime.now().uptimeNanoseconds - start
        let ids = store.augments.map(\.id)
        var times: [UInt64] = []
        for (row, champion) in store.champions.enumerated() {
            let all = engine.scores(champion: champion.name, candidates: ids)
            XCTAssertEqual(all.count, ids.count, champion.id)
            XCTAssertTrue(all.values.allSatisfy { (0...10).contains($0.value) })
            XCTAssertEqual(all, engine.scores(champion: champion.name, candidates: ids.reversed()))
            for offset in stride(from: 0, to: ids.count, by: 4) {
                let offer = Array(ids[offset...].prefix(row.isMultiple(of: 2) ? 4 : 3))
                let items = [store.itemList[times.count % store.itemList.count].id, 3089, 3031]
                let before = DispatchTime.now().uptimeNanoseconds
                let scores = engine.scores(champion: champion.name, candidates: offer, itemIDs: items,
                                           confirmed: ["ARAM_CelestialBody", "ARAM_BacktoBasics"])
                times.append(DispatchTime.now().uptimeNanoseconds - before)
                XCTAssertEqual(scores.count, offer.count)
                XCTAssertTrue(scores.values.allSatisfy { (0...10).contains($0.value) })
            }
        }
        times.sort()
        let p95 = times[times.count * 95 / 100]
        print("Fit ns load \(cold), n \(times.count), p50 \(times[times.count / 2]), p95 \(p95), max \(times.last!)")
        XCTAssertLessThan(p95, 10_000_000)
    }

    func testInvalidIndexIDsAndCaps() throws {
        let store = try ContentStore.bundled()
        let url = try XCTUnwrap(Bundle.mayhemCore.url(forResource: "fit", withExtension: "json"))
        let data = try String(contentsOf: url, encoding: .utf8)
        for text in ["{}", data.replacingOccurrences(of: store.patch, with: "16.23"),
                     data.replacingOccurrences(of: "ARAM_Eureka", with: "ARAM_missing")] {
            XCTAssertFalse(FitEngine(store: store, data: Data(text.utf8)).available)
        }
        let engine = FitEngine(store: store)
        let ids = ["ARAM_ItsCritical", "ARAM_Eureka", "ARAM_FeyMagic", "missing"]
        let base = engine.scores(champion: "Ahri", candidates: ids, itemIDs: [3031, 3089])
        XCTAssertNil(base["missing"])
        XCTAssertEqual(base, engine.scores(champion: "Ahri", candidates: ids, itemIDs: [3031, 3031, -1, 3089],
                                            items: ["Infinity Edge"], confirmed: ["unverified"]))
        let capped = engine.scores(champion: "Ahri", candidates: ids, itemIDs: [3031, 3089, 6676, 3036, 3085],
                                   confirmed: ["ARAM_WitchfulThinking", "ARAM_BacktoBasics"])
        XCTAssertEqual(capped["ARAM_Eureka"]?.context, 2)
        XCTAssertEqual(capped["ARAM_ItsCritical"]?.context, -4)
        XCTAssertEqual(capped["ARAM_FeyMagic"]?.context, -4)
    }
}

extension FitEngineTests {
    func testInventoryProgressAndPriorMechanics() throws {
        let fit = FitEngine(store: try ContentStore.bundled())
        func check(_ id: String, _ items: [Int], _ picks: Set<String>, _ expected: Int) {
            let result = fit.scores(champion: "Ahri", candidates: [id], itemIDs: items, confirmed: picks)
            XCTAssertEqual(result[id]?.context, expected, id)
        }
        check("ARAM_Quest_WoogletsWitchcap", [3089, 3089], [], 1)
        check("ARAM_Quest_WoogletsWitchcap", [3089, 3157], [], 3)
        check("ARAM_Quest_VoidImmolation", [6664, 3068], [], 3)
        check("ARAM_Quest_SteelYourHeart", [3084], [], 1)
        check("Quest_UltraHydra", [3748, 3074, 6698], [], 3)
        check("ARAM_ApexInventor", [3157, 3152], [], 2)
        check("ARAM_ApexInventor", [3089], [], 0)
        check("ForgedByTheMaster", [6653], ["ARAM_HeavyHitter"], 2)
        check("ARAM_LightemUp", [], ["HeavyIsTheCrown"], 2)
        check("ARAM_LightemUp", [], ["HeavyIsTheCrown", "ARAM_Purist_Caster"], 0)
        check("ARAM_TankItOrLeaveIt", [], ["JeweledBracelet"], 1)
        check("ARAM_EtherealWeapon", [], ["ARAM_MysticPunch"], 2)
        check("ARAM_HeavyHitter", [], ["ARAM_BladeWaltz", "GiftoftheDrowned"], -3)
        let unknown = fit.scores(champion: "Ahri", candidates: ["ARAM_Recursion"])["ARAM_Recursion"]
        XCTAssertEqual(unknown?.value, 5)
        XCTAssertEqual(unknown?.limited, true)
        let neutral = fit.scores(champion: "Ahri", candidates: ["ARAM_Recursion"],
                                 grades: ["ARAM_Recursion": AugmentRating(grade: .b, order: 1)])
        XCTAssertEqual(neutral["ARAM_Recursion"]?.limited, true)
    }
}
