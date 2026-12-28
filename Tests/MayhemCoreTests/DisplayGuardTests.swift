import XCTest
@testable import MayhemCore

final class DisplayGuardTests: XCTestCase {
    func testFlagsForbiddenWording() {
        let forbidden = [
            "Has a high win rate on mages.", "Pick rate is low.", "Ban-rate climbing.", "55% winrate", "Strong WR here.",
            "Wins 54% of games.", "52 percent of players pick it.", "Picked in 30% of offers.",
            "S-tier on Ahri.", "This is S tier.", "A+ tier augment.", "Tier 1 augment.", "Top tier with crit.", "top-tier",
            "Very OP on tanks.", "Part of the meta.", "Overpowered with on-hit.",
            "The best augment for mages.", "Better than the others.", "Worse than Deft.", "Strongest option.", "#1 for Jinx", "The # 1 choice",
            "Pick this.", "PICK THIS", "Must pick on Yasuo.", "Must-pick.", "Take this on tanks.", "Always take on mages.",
            "Never take without crit.", "Skip this.", "Reroll this.", "Refresh for something else.", "Keep this.", "Recommended.",
            "We recommend it.", "Worth a reroll.",
        ]
        for text in forbidden {
            XCTAssertFalse(DisplayGuard.violations(in: text).isEmpty, text)
        }
    }

    func testAllowsNeutralWording() {
        let allowed = [
            "Your abilities can critically strike.", "Abilities bestow a shield.", "Keeper of the grove.", "Opens with a dash.",
            "Metal plating adds armor.", "Works with on-hit items.", "Scales with attack speed.", "Deals 10% bonus damage.",
            "Multiplier applies to healing.", "Stops enemy dashes.", "Top lane champions are melee.", "Keeps its stacks on death.",
            "A frontier of damage.", "Pickaxe builds into several items.", "Topaz and gold.", "Gains more range than ranged champions do.",
            "The enemy team is mostly squishy.", "Metamorphosis", "Operates at range.", "Upgrade Infinity Edge", "Takes time to stack.",
        ]
        for text in allowed {
            XCTAssertEqual(DisplayGuard.violations(in: text), [], text)
        }
    }

    func testRerollTipVariant() {
        XCTAssertEqual(DisplayGuard.violations(inRerollTip: "A reroll swaps one card; a refresh of the whole offer is separate."), [])
        XCTAssertFalse(DisplayGuard.violations(in: "A reroll swaps one card.").isEmpty)
        for text in ["Reroll for the best augment.", "Reroll until you see an S-tier card.", "Rerolling raises your win rate.", "Reroll, then pick this."] {
            XCTAssertFalse(DisplayGuard.violations(inRerollTip: text).isEmpty, text)
        }
    }

    func testReportsEachHitOnce() {
        XCTAssertEqual(DisplayGuard.violations(in: "Best with crit, best with haste."), ["ranking wording: \"Best\"", "ranking wording: \"best\""])
        XCTAssertEqual(DisplayGuard.violations(in: "best and best"), ["ranking wording: \"best\""])
    }
}
