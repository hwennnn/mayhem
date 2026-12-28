import XCTest
@testable import MayhemCore

final class ContentTests: XCTestCase {
    func testBundledContentLoads() throws {
        let store = try ContentStore.bundled()
        XCTAssertEqual(store.patch, "16.24")
        XCTAssertEqual(store.augments.filter { !$0.variantOnly }.count, 244)
        XCTAssertGreaterThan(store.augments.filter(\.variantOnly).count, 0)
        XCTAssertGreaterThan(store.champions.count, 150)
        XCTAssertEqual(store.pickLevels, [3, 7, 11, 15])
        XCTAssertFalse(store.rerollTips.isEmpty)
        XCTAssertEqual(store.augment(id: "ARAM_JeweledGauntlet")?.name, "Jeweled Gauntlet")
        XCTAssertNotNil(store.augment(id: "ARAM_JeweledGauntlet")?.effect)
        XCTAssertNil(store.augment(id: "nope"))
    }

    func testItemsAndChampionsCarryIconIds() throws {
        let store = try ContentStore.bundled()
        XCTAssertEqual(store.dataDragonVersion, "16.24.1")
        XCTAssertEqual(store.items, store.itemList.map(\.name))
        XCTAssertEqual(Set(store.items).count, store.items.count)
        XCTAssertEqual(store.itemID(named: "Rabadon's Deathcap"), 3089)
        XCTAssertEqual(store.itemID(named: "rabadons deathcap"), 3089)
        XCTAssertEqual(store.itemID(named: "The Black Cleaver"), store.itemID(named: "Black Cleaver"))
        XCTAssertEqual(store.itemID(named: "Diadem of Songs"), 2530)
        XCTAssertEqual(store.itemID(named: "Fimbulwinter"), 3121)
        XCTAssertNil(store.itemID(named: "Not An Item"))
        XCTAssertEqual(store.champion(named: "Ahri")?.key, 103)
        XCTAssertEqual(Set(store.champions.compactMap(\.key)).count, store.champions.count)
        XCTAssertFalse(store.champSelectHeadings.isEmpty)
    }

    func testCopyLimitsAndKindsAreValidated() throws {
        let long = String(repeating: "word ", count: 30) + "end."
        let store = try ContentStore(
            base: Data("""
            {"patch":"1.1","fetched":"2000-01-01","augments":[{"id":"A","name":"Alpha","rarity":"gold"}],
             "champions":[{"id":"Champ","key":1,"name":"Champ"}],"items":[{"id":7,"name":"Item"}]}
            """.utf8),
            augments: Data("""
            {"A":{"effect":"\(long)","rules":[
                {"when":["melee"],"kind":"bonus","note":"Fine."},
                {"when":["melee"],"weight":5,"note":"Fine."},
                {"when":["melee"],"kind":"tradeoff","weight":3,"note":"\(long)"},
                {"when":["melee"],"note":"Adds damage, range, etc."}]}}
            """.utf8),
            champions: Data("""
            {"Champ":{"damage":"physical","range":"melee","scalesWith":[],"traits":[],"summary":"\(long)","builds":[
                {"name":"One","when":"\(long)","items":["Item","Item","Item","Item","Item"]},{"name":"Two","when":"Short and more","items":["Item"]}]}}
            """.utf8),
            pairs: Data(#"[{"champion":"Champ","augment":"A","kind":"great","note":"\#(long)"}]"#.utf8),
            tips: Data(#"{"pickLevels":[3],"reroll":["x"]}"#.utf8)
        )
        let problems = store.validate()
        let expected = [
            "A effect: 154 characters, limit is 90", "A rule 1: unknown kind \"bonus\"", "A rule 2: weight must be 1, 2 or 3",
            "A rule 3: 154 characters, limit is 110", "A rule 4: ends with filler", "Champ summary: 154 characters, limit is 80",
            "build \"One\" when: 154 characters, limit is 60", "build \"Two\" when: ends with filler", "build \"One\": more than 4 items",
            "pairs.json Champ + A: unknown kind \"great\"", "pairs.json Champ + A: 154 characters, limit is 110",
        ]
        for fragment in expected {
            XCTAssertTrue(problems.contains { $0.contains(fragment) }, "missing: \(fragment)\n\(problems.joined(separator: "\n"))")
        }
        XCTAssertEqual(store.augment(id: "A")?.rules.map(\.weight), [1, 3, 3, 1])
        XCTAssertEqual(store.augment(id: "A")?.rules.map(\.kind), [nil, nil, .tradeoff, nil])
        XCTAssertEqual(store.itemID(named: "Item"), 7)
    }

    func testBundledContentHasNoProblems() throws {
        XCTAssertEqual(try ContentStore.bundled().validate(), [])
    }

    func testChampionLookupAcceptsNameIDAndRawName() throws {
        let store = try ContentStore.bundled()
        for name in ["Wukong", "MonkeyKing", "game_character_displayname_MonkeyKing", "wukong"] {
            XCTAssertEqual(store.champion(named: name)?.id, "MonkeyKing", name)
        }
        XCTAssertEqual(store.champion(named: "Nunu & Willump")?.id, "Nunu")
        XCTAssertEqual(store.champion(named: "Kai'Sa")?.id, "Kaisa")
        XCTAssertNil(store.champion(named: "Nobody"))
    }

    func testProfileDerivesDamageAndRangeTraits() throws {
        let store = try ContentStore.bundled()
        let ahri = try XCTUnwrap(store.champion(named: "Ahri"))
        XCTAssertTrue(ahri.traits.isSuperset(of: [.magic, .ranged, .abilityPower]))
        XCTAssertGreaterThanOrEqual(ahri.builds.count, 2)

        XCTAssertFalse(ahri.role?.isEmpty ?? true)
        XCTAssertTrue(store.champions.allSatisfy { $0.hasProfile && $0.role != nil && $0.builds.count >= 2 })
    }

    func testRoleIsOptionalAndLengthChecked() throws {
        func store(role: String) throws -> ContentStore {
            try ContentStore(
                base: Data(#"{"patch":"1.1","fetched":"2000-01-01","augments":[],"champions":[{"id":"Champ","name":"Champ"},{"id":"Solo","name":"Solo"},{"id":"Bare","name":"Bare"}],"items":["Item"]}"#.utf8),
                augments: Data("{}".utf8),
                champions: Data("""
                {"Champ":{"damage":"physical","range":"melee","scalesWith":[],"traits":[],\(role)"summary":"Fights.","builds":[
                    {"name":"One","when":"x","items":["Item"]},{"name":"Two","when":"y","items":["Item"]}]},
                 "Solo":{"damage":"magic","range":"ranged","scalesWith":[],"traits":[],"builds":[
                    {"name":"One","when":"x","items":["Item"]},{"name":"Two","when":"y","items":["Item"]}]}}
                """.utf8),
                pairs: Data("[]".utf8),
                tips: Data(#"{"pickLevels":[3],"reroll":["x"]}"#.utf8)
            )
        }
        let fine = try store(role: #""role":"Front line","#)
        XCTAssertEqual(fine.champion(named: "Champ")?.role, "Front line")
        XCTAssertNil(fine.champion(named: "Solo")?.role)
        XCTAssertEqual(fine.validate(), [])

        let long = String(repeating: "x", count: ContentStore.roleLimit + 1)
        XCTAssertTrue(try store(role: #""role":"\#(long)","#).validate().contains { $0.contains("role: 41 characters, limit is 40") })
        XCTAssertTrue(try store(role: #""role":"S-tier carry","#).validate().contains { $0.contains("role: tier wording") })

        let unwritten = try XCTUnwrap(fine.champions.first { !$0.hasProfile })
        XCTAssertEqual(unwritten.id, "Bare")
        XCTAssertNil(unwritten.range)
        XCTAssertNil(unwritten.summary)
        XCTAssertNil(unwritten.role)
        XCTAssertTrue(unwritten.traits.isEmpty)
        XCTAssertTrue(unwritten.builds.isEmpty)
    }

    func testValidateReportsEveryKindOfProblem() throws {
        let store = try ContentStore(
            base: Data("""
            {"patch":"1.1","fetched":"2000-01-01",
             "augments":[{"id":"A","name":"Alpha","rarity":"gold"},{"id":"B","name":"Beta","rarity":"silver"}],
             "champions":[{"id":"Champ","name":"Champ"},{"id":"Solo","name":"Solo"}],
             "items":["Real Item"]}
            """.utf8),
            augments: Data("""
            {"A":{"effect":"This is the best one.","rules":[
                {"when":["flying"],"note":"x"},
                {"when":[],"note":"y"},
                {"when":["melee"],"note":"Top tier on melee."}]},
             "Ghost":{"effect":"Unknown."}}
            """.utf8),
            champions: Data("""
            {"Champ":{"damage":"psychic","range":"melee","scalesWith":["AD"],"traits":["swimmer"],"summary":"Has a 55% win rate.",
                      "builds":[{"name":"Only","when":"Always take it.","items":["Fake Item"]}]},
             "Solo":{"damage":"magic","range":"ranged","scalesWith":[],"traits":[],"builds":[
                      {"name":"One","when":"a","items":["Real Item"]},{"name":"Two","when":"b","items":[]}]},
             "Phantom":{"damage":"magic","range":"ranged","scalesWith":[],"traits":[]}}
            """.utf8),
            pairs: Data("""
            [{"champion":"Champ","augment":"A","note":"Pick this."},
             {"champion":"Champ","augment":"A","note":"Again."},
             {"champion":"Nope","augment":"Nada","note":"fine"}]
            """.utf8),
            tips: Data(#"{"pickLevels":[7,3],"reroll":["Reroll when you like.","Rerolling has a 60% win rate."]}"#.utf8)
        )
        let problems = store.validate()
        let expected = [
            "unknown trait \"flying\"", "\"when\" and \"unless\" are both empty", "unknown trait \"swimmer\"", "unknown damage \"psychic\"",
            "unknown augment id \"Ghost\"", "unknown champion id \"Phantom\"",
            "pairs.json Nope + Nada: unknown champion id", "pairs.json Nope + Nada: unknown augment id",
            "listed more than once", "A effect: ranking wording", "A rule 3: tier wording",
            "Champ summary: rate wording", "only one build", "unknown item \"Fake Item\"", "build \"Two\": no items",
            "build \"Only\" when: choice wording", "pairs.json Champ + A: choice wording",
            "pickLevels must be ascending", "tips.json reroll 2: rate wording",
        ]
        for fragment in expected {
            XCTAssertTrue(problems.contains { $0.contains(fragment) }, "missing: \(fragment)\n\(problems.joined(separator: "\n"))")
        }
        XCTAssertFalse(problems.contains { $0.contains("tips.json reroll 1") })
    }
}
