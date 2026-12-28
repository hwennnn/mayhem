import XCTest
@testable import MayhemCore

/// Our tests for the behaviour ported from Wexi-LoL's slot model, plus the rules we added to it.
final class WexiSlotsTests: XCTestCase {
    private func card(_ id: String, _ slot: Int) -> SlotReading {
        .matched(ReadCard(augmentID: id, box: CGRect(x: WexiSlots.centres[slot] - 0.05, y: 0.36, width: 0.1, height: 0.03), slot: slot))
    }

    private func ids(_ cards: [ReadCard]) -> [String] {
        cards.map(\.augmentID)
    }

    func testSlotBoundaries() {
        XCTAssertEqual([0.12, 0.26, 0.3799, 0.38, 0.5, 0.6199, 0.62, 0.74, 0.88].map { WexiSlots.slot(forX: $0) }, [0, 0, 0, 1, 1, 1, 2, 2, 2])
        XCTAssertNil(WexiSlots.slot(forX: 0.11))
        XCTAssertNil(WexiSlots.slot(forX: 0.89))
    }

    func testChangedSlotNeedsTwoReadingsAndKeepsTheOthers() {
        var stable = StableCards()
        let initial = [card("a", 0), card("b", 1), card("c", 2)]
        XCTAssertEqual(ids(stable.observe(initial, exactTriple: false)), [])
        XCTAssertEqual(ids(stable.observe(initial, exactTriple: false)), ["a", "b", "c"])
        XCTAssertEqual(ids(stable.observe([card("d", 0), .empty, .empty], exactTriple: false)), ["a", "b", "c"])
        XCTAssertEqual(ids(stable.observe([card("d", 0), .empty, .empty], exactTriple: false)), ["d", "b", "c"])
        XCTAssertEqual(stable.cards.map(\.slot), [0, 1, 2])
    }

    func testExactTripleCommitsAtOnce() {
        var stable = StableCards()
        XCTAssertEqual(ids(stable.observe([card("a", 0), card("b", 1), card("c", 2)], exactTriple: true)), ["a", "b", "c"])
        XCTAssertEqual(ids(stable.observe([card("a", 0), card("x", 1), card("c", 2)], exactTriple: true)), ["a", "x", "c"])
        XCTAssertEqual(ids(stable.observe([card("y", 0), card("x", 1), card("c", 2)], exactTriple: true)), ["y", "x", "c"])
        XCTAssertEqual(ids(stable.observe([card("p", 0), card("q", 1), card("r", 2)], exactTriple: true)), ["p", "q", "r"])
    }

    func testPartialOrRepeatedIdsAreNotAnExactTriple() {
        var stable = StableCards()
        XCTAssertEqual(ids(stable.observe([card("a", 0), card("b", 1), .empty], exactTriple: true)), [])
        XCTAssertEqual(ids(stable.observe([card("a", 0), card("a", 1), card("c", 2)], exactTriple: true)), ["a"])
    }

    func testRerollAnimationKeepsConfirmedNeighbours() {
        var stable = StableCards()
        _ = stable.observe([card("a", 0), card("b", 1), card("c", 2)], exactTriple: true)
        XCTAssertEqual(ids(stable.observe([card("a", 0), .empty, card("c", 2)], exactTriple: false)), ["a", "b", "c"])
        XCTAssertEqual(ids(stable.observe([card("a", 0), card("z", 1), card("c", 2)], exactTriple: false)), ["a", "b", "c"])
        XCTAssertEqual(ids(stable.observe([card("a", 0), card("z", 1), card("c", 2)], exactTriple: false)), ["a", "z", "c"])
    }

    func testAnIdConfirmedInAnotherSlotIsNotAcceptedTwice() {
        var stable = StableCards()
        _ = stable.observe([card("a", 0), card("b", 1), card("c", 2)], exactTriple: true)
        for _ in 0..<3 {
            XCTAssertEqual(ids(stable.observe([card("a", 0), card("c", 1), card("c", 2)], exactTriple: false)), ["a", "b", "c"])
        }
    }

    func testInterruptedConfirmationStartsAgain() {
        var stable = StableCards()
        _ = stable.observe([card("a", 0), card("b", 1), card("c", 2)], exactTriple: true)
        _ = stable.observe([card("x", 0), card("b", 1), card("c", 2)], exactTriple: false)
        _ = stable.observe([card("y", 0), card("b", 1), card("c", 2)], exactTriple: false)
        XCTAssertEqual(ids(stable.observe([card("x", 0), card("b", 1), card("c", 2)], exactTriple: false)), ["a", "b", "c"])
        XCTAssertEqual(ids(stable.observe([card("x", 0), card("b", 1), card("c", 2)], exactTriple: false)), ["x", "b", "c"])
    }

    func testUnreadableSlotClearsAtOnce() {
        var stable = StableCards()
        _ = stable.observe([card("a", 0), card("b", 1), card("c", 2)], exactTriple: true)
        XCTAssertEqual(ids(stable.observe([card("a", 0), .unreadable, card("c", 2)], exactTriple: false)), ["a", "c"])
        XCTAssertEqual(stable.cards.map(\.slot), [0, 2])
        XCTAssertEqual(ids(stable.observe([card("a", 0), card("b", 1), card("c", 2)], exactTriple: false)), ["a", "c"])
        XCTAssertEqual(ids(stable.observe([card("a", 0), card("b", 1), card("c", 2)], exactTriple: false)), ["a", "b", "c"])
    }

    func testEmptySlotIsKeptForTwoReadingsThenCleared() {
        var stable = StableCards()
        _ = stable.observe([card("a", 0), card("b", 1), card("c", 2)], exactTriple: true)
        let partial: [SlotReading] = [card("a", 0), .empty, card("c", 2)]
        XCTAssertEqual(ids(stable.observe(partial, exactTriple: false)), ["a", "b", "c"])
        XCTAssertEqual(ids(stable.observe(partial, exactTriple: false)), ["a", "b", "c"])
        XCTAssertEqual(ids(stable.observe(partial, exactTriple: false)), ["a", "c"])

        _ = stable.observe([card("a", 0), card("b", 1), card("c", 2)], exactTriple: true)
        _ = stable.observe(partial, exactTriple: false)
        _ = stable.observe(partial, exactTriple: false)
        _ = stable.observe([card("a", 0), card("b", 1), card("c", 2)], exactTriple: false)
        XCTAssertEqual(ids(stable.observe(partial, exactTriple: false)), ["a", "b", "c"])
    }

    func testResetForgetsEverything() {
        var stable = StableCards()
        _ = stable.observe([card("a", 0), card("b", 1), card("c", 2)], exactTriple: true)
        _ = stable.observe([card("x", 0), card("b", 1), card("c", 2)], exactTriple: false)
        stable.reset()
        XCTAssertEqual(stable, StableCards())
        XCTAssertEqual(ids(stable.observe([card("x", 0), .empty, .empty], exactTriple: false)), [])
    }
}
