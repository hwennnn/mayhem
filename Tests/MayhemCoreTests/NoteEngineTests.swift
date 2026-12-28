import XCTest
@testable import MayhemCore

final class NoteEngineTests: XCTestCase {
    private var store: ContentStore!
    private var engine: NoteEngine!

    override func setUpWithError() throws {
        store = try ContentStore.bundled()
        engine = NoteEngine(store: store)
    }

    func testEveryChampionAndAugmentPassesTheGuard() {
        let ids = store.augments.map(\.id)
        var checkedLines = 0
        for champion in store.champions {
            let notes = engine.notes(champion: champion.name, augmentIDs: ids)
            XCTAssertEqual(notes.cards.map(\.augmentID), ids, champion.id)
            XCTAssertNotEqual(notes.builds.count, 1, champion.id)
            XCTAssertEqual(notes.championLine != nil, champion.hasProfile, champion.id)

            for card in notes.cards {
                XCTAssertFalse(card.title.isEmpty && card.effect != nil)
                XCTAssertLessThanOrEqual(card.fit.count, NoteEngine.maxFitLines, "\(champion.id) \(card.augmentID)")
            }
            let builds = notes.builds.flatMap { [$0.name, $0.when] }
            let lines = notes.cards.flatMap { [$0.effect].compactMap { $0 } + $0.fit } + builds + [notes.championLine].compactMap { $0 }
            checkedLines += lines.count
            for line in lines {
                XCTAssertEqual(DisplayGuard.violations(in: line), [], "\(champion.id): \(line)")
            }
        }
        XCTAssertGreaterThan(checkedLines, store.champions.count * 10)
    }

    func testCardTextDoesNotDependOnPositionOrNeighbours() {
        let ids = ["ARAM_GetExcited", "ARAM_BigBrain", "ARAM_BluntForce"]
        let forward = engine.notes(champion: "Ahri", augmentIDs: ids)
        let backward = engine.notes(champion: "Ahri", augmentIDs: ids.reversed())
        XCTAssertEqual(forward.cards.map(\.augmentID), ids)
        XCTAssertEqual(backward.cards, forward.cards.reversed())
        XCTAssertEqual(backward.builds, forward.builds)
        for id in ids {
            XCTAssertEqual(engine.notes(champion: "Ahri", augmentIDs: [id]).cards, forward.cards.filter { $0.augmentID == id })
        }
    }

    func testPairNoteWinsAndEachCardShowsOneLine() throws {
        let card = try XCTUnwrap(engine.notes(champion: "Yasuo", augmentIDs: ["ARAM_ItsCritical"]).cards.first)
        XCTAssertEqual(card.title, "It's Critical")
        XCTAssertEqual(card.effect, "Grants critical strike chance.")
        XCTAssertEqual(card.fit.count, 1)
        XCTAssertTrue(card.fit[0].hasPrefix("Yasuo's passive"))
        XCTAssertEqual(card.source, .pair)
        XCTAssertEqual(card.kind, .synergy)

        let candidates = engine.fitCandidates(champion: "Yasuo", augmentID: "ARAM_ItsCritical")
        XCTAssertEqual(candidates.map(\.source), [.pair, .rule])
        XCTAssertEqual(candidates.first?.note, card.fit[0])
    }

    func testUnlessBlocksARule() throws {
        let jinx = try XCTUnwrap(engine.notes(champion: "Jinx", augmentIDs: ["ARAM_JeweledGauntlet"]).cards.first)
        let ahri = try XCTUnwrap(engine.notes(champion: "Ahri", augmentIDs: ["ARAM_JeweledGauntlet"]).cards.first)
        XCTAssertEqual(jinx.fit, ["Crit chance from your items also applies to your abilities."])
        XCTAssertEqual([jinx.kind, ahri.kind], [.synergy, .tradeoff])
        XCTAssertEqual(ahri.fit.count, 1)
        XCTAssertNotEqual(ahri.fit, jinx.fit)
    }

    func testSameAugmentGivesChampionSpecificLines() {
        func line(_ champion: String, _ augment: String) -> String? {
            let card = engine.notes(champion: champion, augmentIDs: [augment]).cards.first
            XCTAssertLessThanOrEqual(card?.fit.count ?? 0, 1)
            return card?.fit.first
        }
        let mage = "Ahri", marksman = "Jinx", tank = "Leona", carry = "Yasuo"

        XCTAssertEqual(line(mage, "ARAM_HeavyHitter"), "Most of your damage comes from abilities, not basic attacks.")
        XCTAssertEqual(line(marksman, "ARAM_HeavyHitter"), "Triggers on every basic attack you make.")
        XCTAssertEqual(line(tank, "ARAM_HeavyHitter"), "The health you build raises the bonus damage.")
        XCTAssertEqual(line(carry, "ARAM_HeavyHitter"), "Triggers on every basic attack you make.")
        XCTAssertEqual(line("Wukong", "ARAM_HeavyHitter"), "You fight inside basic attack range.")

        XCTAssertEqual(line(mage, "ARAM_ItsCritical"), "Crit chance does nothing for abilities on its own.")
        XCTAssertEqual(line(marksman, "ARAM_ItsCritical"), "Adds to the crit chance your items already give.")
        XCTAssertNil(line(tank, "ARAM_ItsCritical"))
        XCTAssertEqual(line(carry, "ARAM_ItsCritical")?.hasPrefix("Yasuo's passive"), true)

        XCTAssertEqual(line(mage, "ARAM_Deft"), "Most of your damage comes from abilities, not basic attacks.")
        XCTAssertEqual(line(marksman, "ARAM_Deft"), "Most of your damage comes from basic attacks.")
        XCTAssertNil(line(tank, "ARAM_Deft"))
        XCTAssertEqual(line(carry, "ARAM_Deft"), "More attacks mean more on-hit triggers.")
        XCTAssertEqual(line("Garen", "ARAM_Deft"), "Garen's Judgment gains extra spins from attack speed.")

        let kinds = [mage, marksman, tank, carry].map { engine.notes(champion: $0, augmentIDs: ["ARAM_BluntForce"]).cards[0].kind }
        XCTAssertEqual(kinds, [.conflict, .synergy, nil, .synergy])
    }

    func testGenericLineNeverBeatsASpecificOne() {
        let candidates = engine.fitCandidates(champion: "Leona", augmentID: "ARAM_HeavyHitter")
        XCTAssertEqual(candidates.map(\.generic), [false, true])
        XCTAssertEqual(candidates.map(\.order), [1, 0])

        for champion in store.champions where champion.hasProfile {
            for augment in store.augments {
                let ranked = engine.fitCandidates(champion: champion.id, augmentID: augment.id)
                guard let first = ranked.first else { continue }
                XCTAssertEqual(engine.notes(champion: champion.id, augmentIDs: [augment.id]).cards[0].fit, [first.note])
                if first.generic {
                    XCTAssertTrue(ranked.allSatisfy(\.generic), "\(champion.id) \(augment.id)")
                }
                if ranked.contains(where: { $0.source == .pair }) {
                    XCTAssertEqual(first.source, .pair)
                }
            }
        }
    }

    func testRankingOrder() {
        func rule(_ note: String, generic: Bool = false, traits: Int = 1, weight: Int = 1, order: Int) -> FitCandidate {
            FitCandidate(note: note, kind: nil, source: .rule, generic: generic, matchedTraits: traits, weight: weight, order: order)
        }
        let pair = FitCandidate(note: "pair", kind: nil, source: .pair, generic: false, matchedTraits: 0, weight: 0, order: 0)
        let ranked = NoteEngine.ranked([
            rule("generic heavy", generic: true, weight: 3, order: 0), rule("one trait", order: 1), rule("one trait heavy", weight: 3, order: 2),
            rule("two traits", traits: 2, order: 3), rule("one trait tie", order: 4), pair, rule("two traits heavy", traits: 2, weight: 2, order: 5),
        ])
        XCTAssertEqual(ranked.map(\.note), ["pair", "two traits heavy", "two traits", "one trait heavy", "one trait", "one trait tie", "generic heavy"])
    }

    func testGenericMeansOneBroadTraitOnly() {
        XCTAssertTrue(FitRule(when: [.melee], note: "").isGeneric)
        XCTAssertTrue(FitRule(when: [.magic], unless: [.tank], note: "").isGeneric)
        XCTAssertFalse(FitRule(when: [.melee, .physical], note: "").isGeneric)
        XCTAssertFalse(FitRule(when: [.tank], note: "").isGeneric)
    }

    func testBuildsRankByOwnedItemsThenFileOrder() {
        let none = engine.notes(champion: "Ahri", augmentIDs: [], ownedItems: [])
        XCTAssertEqual(none.builds.map(\.name), ["Burst", "Long fights", "Safe"])
        XCTAssertEqual(none.builds.map(\.reason), ["The enemy team is mostly squishy.", "The enemy team has several tanks or bruisers.", "Enemy divers keep reaching you."])
        XCTAssertEqual(engine.notes(champion: "Ahri", augmentIDs: []), none)

        let owned = engine.notes(champion: "Ahri", augmentIDs: [], ownedItems: ["Liandry's Torment", "Void Staff", "Boots", "Zhonya's Hourglass"])
        XCTAssertEqual(owned.builds.map(\.name), ["Long fights", "Burst", "Safe"])
        XCTAssertEqual(owned.builds.map(\.reason), ["You own 2 of 4", "You own 1 of 4", "You own 1 of 4"])
        XCTAssertTrue(owned.builds.allSatisfy { $0.items.count <= 4 })
        for build in owned.builds {
            XCTAssertEqual(DisplayGuard.violations(in: build.reason ?? ""), [])
        }

        let garen = engine.notes(champion: "Garen", augmentIDs: [], ownedItems: ["The Black Cleaver"])
        XCTAssertEqual(garen.builds.first?.name, "Bruiser")
        XCTAssertEqual(garen.builds.first?.reason, "You own 1 of 4")
        XCTAssertLessThanOrEqual(garen.builds.count, NoteEngine.maxBuilds)
    }

    func testAugmentWithoutContentShowsOnlyItsName() throws {
        let card = try XCTUnwrap(engine.notes(champion: "Ahri", augmentIDs: ["ARAM_BigBrain"]).cards.first)
        XCTAssertEqual(card, CardNote(augmentID: "ARAM_BigBrain", title: "Big Brain", effect: nil, fit: []))
    }

    func testUnknownOrMissingChampionGetsEffectsOnly() {
        for champion in [nil, "Nobody", ""] as [String?] {
            let notes = engine.notes(champion: champion, augmentIDs: ["ARAM_ItsCritical", "ARAM_Deft"])
            XCTAssertEqual(notes.cards.count, 2)
            XCTAssertTrue(notes.cards.allSatisfy { $0.fit.isEmpty && $0.effect != nil })
            XCTAssertTrue(notes.builds.isEmpty)
            XCTAssertNil(notes.championLine)
        }
    }

    func testChampionWithoutProfileGetsNoFitOrBuilds() throws {
        let unwritten = try XCTUnwrap(store.champions.first { !$0.hasProfile })
        let notes = engine.notes(champion: unwritten.name, augmentIDs: store.augments.map(\.id))
        XCTAssertTrue(notes.cards.allSatisfy(\.fit.isEmpty))
        XCTAssertTrue(notes.builds.isEmpty)
        XCTAssertNil(notes.championLine)
    }

    func testBuildsKeepFileOrderAndLiveClientNamesResolve() {
        let notes = engine.notes(champion: "game_character_displayname_MonkeyKing", augmentIDs: [])
        XCTAssertEqual(notes.builds.map(\.name), ["Bruiser", "Lethality"])
        XCTAssertEqual(notes.championLine?.hasPrefix("Wukong: physical damage, melee, scales with AD."), true)
    }

    func testUnknownAugmentIDsAreLeftOut() {
        XCTAssertEqual(engine.notes(champion: "Ahri", augmentIDs: ["nope", "ARAM_Deft"]).cards.map(\.augmentID), ["ARAM_Deft"])
    }

    func testGuardDropsBadLinesAtRuntime() throws {
        let store = try ContentStore(
            base: Data("""
            {"patch":"1.1","fetched":"2000-01-01",
             "augments":[{"id":"A","name":"Alpha","rarity":"gold"},{"id":"B","name":"Beta","rarity":"silver"}],
             "champions":[{"id":"Champ","name":"Champ"}],"items":["Item"]}
            """.utf8),
            augments: Data("""
            {"A":{"effect":"The best augment.","rules":[
                {"when":["melee"],"note":"Must pick on melee."},{"when":["melee"],"note":"Works in melee range."}]},
             "B":{"effect":"Grants armor.","rules":[{"when":["melee"],"note":"Fine."}]}}
            """.utf8),
            champions: Data("""
            {"Champ":{"damage":"physical","range":"melee","scalesWith":[],"traits":[],"summary":"S-tier bruiser.",
                      "builds":[{"name":"Best build","when":"x","items":["Item"]},{"name":"Other","when":"y","items":["Item"]}]}}
            """.utf8),
            pairs: Data(#"[{"champion":"Champ","augment":"B","note":"Take this."}]"#.utf8),
            tips: Data(#"{"pickLevels":[3],"reroll":["x"]}"#.utf8)
        )
        let notes = NoteEngine(store: store).notes(champion: "Champ", augmentIDs: ["A", "B"])
        XCTAssertEqual(notes.cards, [
            CardNote(augmentID: "A", title: "Alpha", effect: nil, fit: ["Works in melee range."]),
            CardNote(augmentID: "B", title: "Beta", effect: "Grants armor.", fit: ["Fine."]),
        ])
        XCTAssertTrue(notes.builds.isEmpty)
        XCTAssertNil(notes.championLine)
    }
}
