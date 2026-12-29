import XCTest
@testable import Mayhem
@testable import MayhemCore

/// Stratified mechanics check, not a model of how often players see any given offer.
final class FitCoverageTests: XCTestCase {
    func testOrdinaryOfflineOffers() throws {
        let store = try ContentStore.bundled()
        let fit = FitEngine(store: store)
        let pools = [Rarity.silver, .gold, .prismatic].map { rarity in
            store.augments.filter { !$0.variantOnly && $0.rarity == rarity }.map(\.id).sorted()
        }
        let all = pools.flatMap { $0 }
        XCTAssertEqual(Set(all).count, all.count)
        for count in [3, 4] {
            var random = SeededGenerator(seed: 217)
            var totals = [Totals(), Totals()]
            for champion in store.champions {
                for pool in pools {
                    for round in 0..<8 {
                        let ids = Array(pool.shuffled(using: &random).prefix(count))
                        let builds = champion.builds
                        let items = builds.isEmpty ? [] : Array(builds[round % builds.count].items.prefix(2))
                        var picks = Set<String>()
                        while picks.count < 2 {
                            let id = try XCTUnwrap(all.randomElement(using: &random))
                            if !ids.contains(id) { picks.insert(id) }
                        }
                        for context in 0...1 {
                            let scores = fit.scores(champion: champion.name, candidates: ids,
                                                    items: context == 0 ? [] : items,
                                                    confirmed: context == 0 ? [] : picks)
                            XCTAssertEqual(scores.count, count)
                            totals[context].record(Array(scores.values))
                        }
                    }
                }
            }
            for (context, row) in totals.enumerated() {
                XCTAssertEqual(row.offers, store.champions.count * 24)
                XCTAssertGreaterThan(row.supported, 0)
                print("offline \(count) cards, context \(context), \(row)")
            }
        }
    }

    private struct Totals {
        var offers = 0, cards = 0, supported = 0, anySupport = 0, fullSupport = 0
        var tiedTop = 0, allTie = 0, anyTie = 0

        mutating func record(_ scores: [FitScore]) {
            let known = scores.filter { !$0.limited }.count
            let values = scores.map(\.value)
            offers += 1
            cards += scores.count
            supported += known
            if known > 0 { anySupport += 1 }
            if known == scores.count { fullSupport += 1 }
            if values.filter({ $0 == values.max() }).count > 1 { tiedTop += 1 }
            if Set(values).count == 1 { allTie += 1 }
            if Set(values).count < scores.count { anyTie += 1 }
        }
    }
}
