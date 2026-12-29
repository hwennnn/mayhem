import XCTest
@testable import MayhemCore

/// Offers from the simulated review (`Scripts/simulate_offers.py`) that showed a wrong or empty note.
/// Each case names what the reader saw; the assertion is on behaviour (which kind of line, if any), not wording.
final class OfferRegressionTests: XCTestCase {
    private var store: ContentStore!
    private var engine: NoteEngine!

    override func setUpWithError() throws {
        store = try ContentStore.bundled()
        engine = NoteEngine(store: store)
    }

    private func card(_ champion: String, _ augment: String, file: StaticString = #filePath, line: UInt = #line) -> CardNote {
        let cards = engine.notes(champion: champion, augmentIDs: [augment]).cards
        XCTAssertEqual(cards.count, 1, "\(champion) + \(augment)", file: file, line: line)
        return cards.first ?? CardNote(augmentID: augment, title: "", effect: nil, fit: [])
    }

    func testKitSpecificNotesForSpinsAndSpellCooldowns() {
        XCTAssertEqual(card("Garen", "ARAM_SpinToWin").source, .pair)
        XCTAssertEqual(card("Ahri", "ARAM_Recursion").source, .pair)
    }

    /// "A kit that seldom attacks" was shown to melee fighters because they lacked an attacker tag.
    func testAttackAugmentsDoNotCallFightersNonAttackers() {
        for champion in ["Fiora", "Garen", "Pyke", "Urgot", "Alistar"] {
            for augment in ["ARAM_DualWield", "BouncingBees", "Upgrade_SwordOfBlossom", "ARAM_HeavyHitter"] {
                XCTAssertNotEqual(card(champion, augment).kind, .conflict, "\(champion) + \(augment)")
            }
        }
        // The line still reaches the ranged spell casters it was written for.
        XCTAssertEqual(card("Ahri", "ARAM_DualWield").kind, .conflict)
        XCTAssertEqual(card("Karthus", "ARAM_HeavyHitter").kind, .conflict)
    }

    /// Kennen owned Nashor's Tooth from his own attack-speed build while the card said he seldom attacks.
    func testMagesWithAnAttackBuildGetTheAttackLine() {
        for champion in ["Kennen", "Neeko", "Kayle", "Azir"] {
            XCTAssertEqual(card(champion, "ARAM_DualWield").kind, .synergy, champion)
        }
    }

    /// Conflict rules that fire on a missing tag never apply to a champion outside the melee/ranged spell-caster group
    /// they were retargeted to, and no rule fires without any condition.
    func testAbsenceRulesAreNarrow() {
        for augment in store.augments {
            for rule in augment.rules where rule.when.isEmpty {
                XCTAssertFalse(rule.unless.isEmpty, augment.id)
                XCTAssertTrue(rule.isGeneric, augment.id)
                XCTAssertTrue(rule.unless.isSubset(of: [.healer, .shielder]), "\(augment.id): only ally heal and shield tags are complete enough")
            }
        }
    }

    /// "With no dash or stealth the speed never triggers" was shown to champions that have stealth.
    func testStealthCountsForShadowRunner() {
        for champion in ["Twitch", "Senna", "Evelynn"] {
            XCTAssertEqual(card(champion, "ARAM_ShadowRunner").kind, .synergy, champion)
        }
        XCTAssertEqual(card("Jinx", "ARAM_ShadowRunner").kind, .conflict)
    }

    /// Lines that rested on an incomplete tag or on build habits were deleted; these offers now show the effect alone.
    func testDeletedClaimsStayGone() {
        let silent = [
            ("Karthus", "ARAM_CantTouchThis"),   // "a short ultimate cooldown"
            ("Taliyah", "ARAM_Dashing"),         // "no ability counts as a dash"
            ("Qiyana", "ARAM_ProteinShake"),     // ignored self-heals and shields
            ("Ryze", "ARAM_Dashing"),            // tagged immobile despite a teleport
        ]
        for (champion, augment) in silent {
            let card = card(champion, augment)
            XCTAssertNotNil(card.effect, "\(champion) + \(augment)")
            XCTAssertEqual(card.fit, [], "\(champion) + \(augment)")
        }
        for augment in store.augments {
            for rule in augment.rules {
                XCTAssertFalse(rule.note.contains("does not buy"), "\(augment.id): build habits are not game text")
            }
        }
    }

    /// Ally heal and shield augments: healers get the specific line, Fiora's heal zone is named, others get the generic one.
    func testAllyHealAugmentsFollowTheKit() {
        for augment in ["ARAM_AllForYou", "Sound_Barrier"] {
            XCTAssertEqual(card("Sona", augment).kind, .synergy, augment)
            XCTAssertEqual(card("Garen", augment).kind, .conflict, augment)
        }
        let fiora = card("Fiora", "ARAM_AllForYou")
        XCTAssertEqual(fiora.source, .pair)
        XCTAssertNotEqual(fiora.kind, .conflict)
    }

    /// An absolute claim ("does nothing", "nothing to heal from") is wrong when basic attacks still use the stat.
    func testCritAugmentsOnMagesAreNotAbsolute() {
        for augment in ["ARAM_ItsCritical", "ARAM_SoulSiphon"] {
            let line = card("Ahri", augment).fit.first ?? ""
            XCTAssertFalse(line.isEmpty, augment)
            XCTAssertFalse(line.lowercased().contains("nothing"), line)
        }
    }

    /// The awkward simulator cases: unknown champion, variant names and items outside any build.
    func testAwkwardOffersStayQuiet() throws {
        let unknown = engine.notes(champion: "Nobody the Unseen", augmentIDs: ["ARAM_DualWield"], ownedItems: ["Boots"])
        XCTAssertEqual(unknown.cards.map(\.fit), [[]])
        XCTAssertNotNil(unknown.cards.first?.effect)
        XCTAssertTrue(unknown.builds.isEmpty)

        let profile = try XCTUnwrap(store.champion(named: "Yasuo"))
        let stray = engine.notes(champion: "Yasuo", augmentIDs: [], ownedItems: ["Bramble Vest", "Not An Item"])
        XCTAssertEqual(stray.builds.map(\.name), profile.builds.map(\.name))
        XCTAssertEqual(stray.builds.map(\.reason), profile.builds.map(\.when))
    }
}

extension OfferRegressionTests {
    func testMageAttacksCanStillUseDoubleTapAndItemsNeedNotGrantPower() {
        let notes = engine.notes(champion: "Ahri", augmentIDs: ["ARAM_DoubleTap", "ARAM_BigBrain", "ARAM_JeweledGauntlet"],
                                 ownedItems: ["Infinity Edge", "Boots"])
        XCTAssertEqual(notes.cards.first?.kind, .tradeoff)
        XCTAssertFalse(notes.cards.flatMap(\.fit).contains { $0.contains("never happens") || $0.contains("every item") })
    }
}
