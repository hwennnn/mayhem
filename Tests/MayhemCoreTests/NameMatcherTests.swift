import XCTest
@testable import MayhemCore

final class NameMatcherTests: XCTestCase {
    private var matcher: NameMatcher!

    override func setUpWithError() throws {
        matcher = NameMatcher(augments: try ContentStore.bundled().augments)
    }

    private func assertMatch(_ text: String, _ expected: String?, line: UInt = #line) {
        XCTAssertEqual(matcher.match(text)?.name, expected, "\"\(text)\"", line: line)
    }

    func testEveryAugmentNameMatchesItself() throws {
        for augment in try ContentStore.bundled().augments where !NameMatcher.normalise(augment.name).isEmpty {
            XCTAssertEqual(matcher.match(augment.name)?.id, augment.id, augment.name)
            XCTAssertEqual(matcher.match(augment.name.uppercased())?.id, augment.id, augment.name)
        }
    }

    func testIgnoresCasePunctuationSpacingAndDiacritics() {
        assertMatch("get excited", "Get Excited!")
        assertMatch("GET EXCITED!", "Get Excited!")
        assertMatch("  Jeweled   Gauntlet ", "Jeweled Gauntlet")
        assertMatch("Cant Touch This", "Can't Touch This")
        assertMatch("Transmute Gold", "Transmute: Gold")
        assertMatch("Jéweled Gauntlet", "Jeweled Gauntlet")
        assertMatch("First Aid Kit", "First-Aid Kit")
    }

    func testToleratesOCRMisreads() {
        assertMatch("B1unt F0rce", "Blunt Force")
        assertMatch("Jewe1ed Gaunt1et", "Jeweled Gauntlet")
        assertMatch("5coped Weapons", "Scoped Weapons")
        assertMatch("Witchful Thlnking", "Witchful Thinking")
        assertMatch("Syrnphony of War", "Symphony of War")
        assertMatch("Infemal Conduit", "Infernal Conduit")
        assertMatch("Jeweled Gauntle", "Jeweled Gauntlet")
        assertMatch("Jeweled Gauntlett", "Jeweled Gauntlet")
        assertMatch("Critical Heaiing", "Critical Healing")
        assertMatch("Courage of the Colosus", "Courage of the Colossus")
        assertMatch("Upgrade Infinty Edge", "Upgrade Infinity Edge")
        assertMatch("Transmute: Prismatlc", "Transmute: Prismatic")
        assertMatch("Transmute Go1d", "Transmute: Gold")
    }

    func testStatsFamilyStaysDistinct() {
        assertMatch("Stats!", "Stats!")
        assertMatch("Stats", "Stats!")
        assertMatch("Stats on Stats!", "Stats on Stats!")
        assertMatch("Stats on Stats", "Stats on Stats!")
        assertMatch("Stats on Stats on Stats!", "Stats on Stats on Stats!")
        assertMatch("5tats on Stats on 5tats", "Stats on Stats on Stats!")
        assertMatch("Stats on", nil)
        assertMatch("Stats on Stats on", nil)
        assertMatch("Stat", nil)
        assertMatch("State", nil)
    }

    func testTransmuteFamilyStaysDistinct() {
        assertMatch("Transmute: Gold", "Transmute: Gold")
        assertMatch("Transmute: Prismatic", "Transmute: Prismatic")
        assertMatch("Transmute: Chaos", "Transmute: Chaos")
        assertMatch("Transmute", nil)
        assertMatch("Transmute:", nil)
        assertMatch("Transmute: C", nil)
    }

    func testScopedFamilyStaysDistinct() {
        assertMatch("Scoped Weapons", "Scoped Weapons")
        assertMatch("Scopier Weapons", "Scopier Weapons")
        assertMatch("Scopiest Weapons", "Scopiest Weapons")
        assertMatch("Scope Weapons", nil)
    }

    func testRejectsGarbageAndOrdinaryText() {
        for text in [
            "", " ", "!", "a", "ab", "xq", "the", "1234", "???", "on", "Gold", "Upgrade", "Weapons",
            "Choose an augment", "Your abilities can critically strike.",
            "Gain ability haste and movement speed", "SIMULATION", "Level 7", "12:34",
            "The quick brown fox jumps over the lazy dog",
        ] {
            assertMatch(text, nil)
        }
    }

    func testAmbiguousNamesReturnNil() {
        func augment(_ id: String, _ name: String) -> Augment {
            Augment(id: id, name: name, rarity: .gold, effect: nil, rules: [], variantOnly: false)
        }
        let matcher = NameMatcher(augments: [
            augment("a", "Golden Harvest"), augment("b", "Golden Harvests"), augment("c", "Twin Fire"), augment("d", "Twinfire!"),
        ])
        XCTAssertEqual(matcher.match("Golden Harvest")?.id, "a")
        XCTAssertNil(matcher.match("Golden Harvext"))
        XCTAssertNil(matcher.match("Twin Fire"))
    }

    func testEditDistance() {
        XCTAssertEqual(NameMatcher.editDistance(Array("kitten"), Array("sitting")), 3)
        XCTAssertEqual(NameMatcher.editDistance(Array(""), Array("abc")), 3)
        XCTAssertEqual(NameMatcher.editDistance(Array("abc"), Array("abc")), 0)
    }
}
