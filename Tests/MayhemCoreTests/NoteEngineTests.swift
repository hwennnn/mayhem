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
        let card = try XCTUnwrap(engine.notes(champion: "Twitch", augmentIDs: ["ARAM_DualWield"]).cards.first)
        XCTAssertEqual(card.title, "Dual Wield")
        XCTAssertEqual(card.effect, store.augment(id: "ARAM_DualWield")?.effect)
        XCTAssertNotNil(card.effect)
        XCTAssertEqual(card.fit.count, 1)
        XCTAssertEqual(card.source, .pair)
        XCTAssertEqual(card.kind, .synergy)

        let candidates = engine.fitCandidates(champion: "Twitch", augmentID: "ARAM_DualWield")
        XCTAssertEqual(candidates.first?.source, .pair)
        XCTAssertGreaterThan(candidates.count, 1)
        XCTAssertTrue(candidates.dropFirst().allSatisfy { $0.source == .rule })
        XCTAssertEqual(candidates.first?.note, card.fit[0])
        XCTAssertEqual(Set(candidates.map(\.note)).count, candidates.count)
    }

    func testUnlessBlocksARule() throws {
        let rules = try XCTUnwrap(store.augment(id: "ARAM_ShadowRunner")).rules
        let blocked = try XCTUnwrap(rules.first { $0.kind == .conflict && !$0.unless.isEmpty })
        let jinx = try XCTUnwrap(store.champion(named: "Jinx"))
        let twitch = try XCTUnwrap(store.champion(named: "Twitch"))
        XCTAssertTrue(blocked.when.isSubset(of: jinx.traits) && blocked.when.isSubset(of: twitch.traits))
        XCTAssertTrue(blocked.unless.isDisjoint(with: jinx.traits))
        XCTAssertFalse(blocked.unless.isDisjoint(with: twitch.traits))

        let open = try XCTUnwrap(engine.notes(champion: "Jinx", augmentIDs: ["ARAM_ShadowRunner"]).cards.first)
        let shut = try XCTUnwrap(engine.notes(champion: "Twitch", augmentIDs: ["ARAM_ShadowRunner"]).cards.first)
        XCTAssertEqual(open.fit, [blocked.note])
        XCTAssertEqual([open.kind, shut.kind], [.conflict, .synergy])
        XCTAssertFalse(engine.fitCandidates(champion: "Twitch", augmentID: "ARAM_ShadowRunner").contains { $0.note == blocked.note })
    }

    /// One augment, read for different champions: the line and its kind follow the kit, never the card's position.
    func testSameAugmentGivesChampionSpecificLines() {
        func card(_ champion: String, _ augment: String) -> CardNote? {
            let card = engine.notes(champion: champion, augmentIDs: [augment]).cards.first
            XCTAssertLessThanOrEqual(card?.fit.count ?? 0, 1)
            return card
        }
        // spell mage, crit marksman, on-hit mage, champion with a handwritten pair, tank
        let dualWield = ["Ahri", "Jinx", "Kennen", "Twitch", "Leona"].map { card($0, "ARAM_DualWield") }
        XCTAssertEqual(dualWield.map { $0?.kind }, [.conflict, .synergy, .synergy, .synergy, nil])
        XCTAssertEqual(dualWield.map { $0?.source }, [.rule, .rule, .rule, .pair, NoteSource.none])
        XCTAssertEqual(Set(dualWield.compactMap { $0?.fit.first }).count, 4)
        XCTAssertEqual(Set(dualWield.map { $0?.effect }).count, 1)

        let heavyHitter = ["Ahri", "Jinx", "Leona", "Sion"].map { card($0, "ARAM_HeavyHitter") }
        XCTAssertEqual(heavyHitter.map { $0?.kind }, [.conflict, nil, .synergy, .synergy])
        XCTAssertEqual(heavyHitter.map { $0?.source }, [.rule, NoteSource.none, .rule, .pair])
        XCTAssertEqual(Set(heavyHitter.compactMap { $0?.fit.first }).count, 3)

        let shadowRunner = ["Ahri", "Jinx", "Twitch", "Sion"].map { card($0, "ARAM_ShadowRunner") }
        XCTAssertEqual(shadowRunner.map { $0?.kind }, [.synergy, .conflict, .synergy, nil])
        XCTAssertEqual(Set(shadowRunner.compactMap { $0?.fit.first }).count, 3)
    }

    func testGenericLineNeverBeatsASpecificOne() {
        // A rule with no `when` is the least specific kind: it only shows where nothing specific applies.
        let healer = engine.fitCandidates(champion: "Sona", augmentID: "ARAM_AllForYou")
        XCTAssertFalse(healer.isEmpty)
        XCTAssertTrue(healer.allSatisfy { !$0.generic && $0.kind == .synergy })
        let other = engine.fitCandidates(champion: "Garen", augmentID: "ARAM_AllForYou")
        XCTAssertEqual(other.map(\.generic), [true])
        XCTAssertEqual(other.map(\.matchedTraits), [0])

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
        XCTAssertTrue(FitRule(when: [], unless: [.healer], note: "").isGeneric)
    }

    func testRuleWithoutWhenMatchesOnlyThroughUnlessAndLosesToSpecificRules() throws {
        XCTAssertTrue(FitRule(when: [], unless: [.healer], note: "").matches([.tank]))
        XCTAssertFalse(FitRule(when: [], unless: [.healer], note: "").matches([.tank, .healer]))
        XCTAssertFalse(FitRule(when: [], note: "").matches([.tank]))

        let engine = NoteEngine(store: try Self.miniStore())
        let ranked = engine.fitCandidates(champion: "Champ", augmentID: "A")
        XCTAssertEqual(ranked.map(\.note), ["Specific line.", "No heal in the kit."])
        XCTAssertEqual(ranked.map(\.generic), [false, true])
        XCTAssertEqual(ranked.map(\.weight), [1, 3])
        XCTAssertEqual(engine.notes(champion: "Champ", augmentIDs: ["A"]).cards[0].fit, ["Specific line."])
        XCTAssertEqual(engine.fitCandidates(champion: "Champ", augmentID: "B"), [])
    }

    private static func miniStore() throws -> ContentStore {
        try ContentStore(
            base: Data("""
            {"patch":"1.1","fetched":"2000-01-01",
             "augments":[{"id":"A","name":"Alpha","rarity":"gold"},{"id":"B","name":"Beta","rarity":"silver"},{"id":"N","name":"Naked","rarity":"silver"}],
             "champions":[{"id":"Champ","name":"Champ"},{"id":"Solo","name":"Solo"}],"items":["Item"]}
            """.utf8),
            augments: Data("""
            {"A":{"effect":"Grants armor.","rules":[
                {"when":[],"unless":["healer"],"kind":"conflict","weight":3,"note":"No heal in the kit."},
                {"when":["tank"],"kind":"synergy","note":"Specific line."}]},
             "B":{"effect":"Grants health.","rules":[{"when":[],"unless":["tank"],"note":"Not for tanks."}]}}
            """.utf8),
            champions: Data("""
            {"Champ":{"damage":"physical","range":"melee","scalesWith":[],"traits":["tank"],"role":"Front line","summary":"Stands in front.",
                      "builds":[{"name":"One","when":"x","items":["Item"]},{"name":"Two","when":"y","items":["Item"]}]}}
            """.utf8),
            pairs: Data("[]".utf8),
            tips: Data(#"{"pickLevels":[3],"reroll":["x"]}"#.utf8)
        )
    }

    func testBuildsRankByOwnedItemsThenFileOrder() throws {
        let profile = try XCTUnwrap(store.champion(named: "Ahri"))
        XCTAssertEqual(profile.builds.count, 3)
        let none = engine.notes(champion: "Ahri", augmentIDs: [], ownedItems: [])
        XCTAssertEqual(none.builds.map(\.name), profile.builds.map(\.name))
        XCTAssertEqual(none.builds.map(\.reason), profile.builds.map(\.when))
        XCTAssertEqual(engine.notes(champion: "Ahri", augmentIDs: []), none)

        // Own two items of the last build and one of nothing else: it moves to the front, the rest keep file order.
        let last = profile.builds[2]
        let others = Set(profile.builds.prefix(2).flatMap(\.items))
        let mine = Array(last.items.filter { !others.contains($0) }.prefix(2))
        XCTAssertEqual(mine.count, 2)
        let owned = engine.notes(champion: "Ahri", augmentIDs: [], ownedItems: mine + ["Boots"])
        XCTAssertEqual(owned.builds.map(\.name), [last.name, profile.builds[0].name, profile.builds[1].name])
        XCTAssertEqual(owned.builds.map(\.reason), ["You own 2 of \(last.items.count)", profile.builds[0].when, profile.builds[1].when])
        XCTAssertTrue(owned.builds.allSatisfy { $0.items.count <= BuildPath.shownItems })
        for build in owned.builds {
            XCTAssertEqual(DisplayGuard.violations(in: build.reason ?? ""), [])
        }

        // Item names from the Live Client can differ slightly from the build text.
        let garen = engine.notes(champion: "Garen", augmentIDs: [], ownedItems: ["The Black Cleaver"])
        XCTAssertFalse(garen.builds.flatMap(\.items).contains("Black Cleaver"))
        let finished = engine.notes(champion: "Ahri", augmentIDs: [], ownedItems: last.items)
        XCTAssertFalse(finished.builds.contains { $0.name == last.name })
        XCTAssertEqual(garen.builds.first?.reason?.hasPrefix("You own 1 of "), true)
        XCTAssertLessThanOrEqual(garen.builds.count, NoteEngine.maxBuilds)
    }

    func testAugmentWithoutContentShowsOnlyItsName() throws {
        let card = try XCTUnwrap(NoteEngine(store: try Self.miniStore()).notes(champion: "Champ", augmentIDs: ["N"]).cards.first)
        XCTAssertEqual(card, CardNote(augmentID: "N", title: "Naked", effect: nil, fit: []))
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
        let mini = try Self.miniStore()
        let unwritten = try XCTUnwrap(mini.champions.first { !$0.hasProfile })
        let notes = NoteEngine(store: mini).notes(champion: unwritten.name, augmentIDs: mini.augments.map(\.id))
        XCTAssertEqual(notes.cards.count, 3)
        XCTAssertTrue(notes.cards.allSatisfy(\.fit.isEmpty))
        XCTAssertTrue(notes.builds.isEmpty)
        XCTAssertNil(notes.championLine)
        XCTAssertTrue(store.champions.allSatisfy(\.hasProfile), "every bundled champion has a written profile")
    }

    func testBuildsKeepFileOrderAndLiveClientNamesResolve() throws {
        let profile = try XCTUnwrap(store.champion(named: "Wukong"))
        let notes = engine.notes(champion: "game_character_displayname_MonkeyKing", augmentIDs: [])
        XCTAssertEqual(notes.builds.map(\.name), profile.builds.map(\.name))
        XCTAssertEqual(notes.championLine?.hasPrefix("Wukong: physical damage, melee, scales with "), true)
        XCTAssertEqual(notes.championLine?.hasSuffix(profile.summary ?? "?"), true)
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
