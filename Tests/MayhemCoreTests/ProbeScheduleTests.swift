import XCTest
@testable import MayhemCore

final class ProbeScheduleTests: XCTestCase {
    private func input(previous: Int?, level: Int, picker: TimeInterval? = nil, manual: Bool = false, inGame: Bool = true) -> ProbeSchedule.Input {
        ProbeSchedule.Input(inGame: inGame, previousLevel: previous, level: level, secondsSincePicker: picker, manualRequest: manual)
    }

    func testNoProbingWithoutAGame() {
        var schedule = ProbeSchedule(pickLevels: [3, 7, 11, 15])
        XCTAssertNil(schedule.nextDelay(input(previous: nil, level: 0, inGame: false), now: 0))
        XCTAssertNil(schedule.nextDelay(input(previous: nil, level: 0, manual: true, inGame: false), now: 5))
    }

    func testFastForAMinuteAfterGameStartThenSlow() {
        var schedule = ProbeSchedule(pickLevels: [3, 7, 11, 15])
        XCTAssertEqual(schedule.nextDelay(input(previous: nil, level: 1), now: 100), 1)
        XCTAssertEqual(schedule.nextDelay(input(previous: 1, level: 1), now: 159), 1)
        XCTAssertEqual(schedule.nextDelay(input(previous: 1, level: 1), now: 160), 6)
        XCTAssertEqual(schedule.nextDelay(input(previous: 1, level: 2), now: 170), 6)
    }

    func testReachingAPickLevelStartsAFastWindow() {
        var schedule = ProbeSchedule(pickLevels: [3, 7, 11, 15])
        _ = schedule.nextDelay(input(previous: nil, level: 1), now: 0)
        XCTAssertEqual(schedule.nextDelay(input(previous: 2, level: 2), now: 200), 6)
        XCTAssertEqual(schedule.nextDelay(input(previous: 2, level: 3), now: 206), 1)
        XCTAssertEqual(schedule.nextDelay(input(previous: 3, level: 3), now: 265), 1)
        XCTAssertEqual(schedule.nextDelay(input(previous: 3, level: 3), now: 266), 6)
        XCTAssertEqual(schedule.nextDelay(input(previous: 3, level: 4), now: 300), 6)
    }

    func testSkippingPastAPickLevelStillCounts() {
        var schedule = ProbeSchedule(pickLevels: [3, 7, 11, 15])
        _ = schedule.nextDelay(input(previous: nil, level: 5), now: 0)
        XCTAssertEqual(schedule.nextDelay(input(previous: 5, level: 6), now: 100), 6)
        XCTAssertEqual(schedule.nextDelay(input(previous: 6, level: 8), now: 106), 1)
    }

    func testVisiblePickerKeepsProbingFast() {
        var schedule = ProbeSchedule(pickLevels: [3])
        _ = schedule.nextDelay(input(previous: nil, level: 5), now: 0)
        XCTAssertEqual(schedule.nextDelay(input(previous: 5, level: 5, picker: 0), now: 500), 1)
        XCTAssertEqual(schedule.nextDelay(input(previous: 5, level: 5, picker: 2), now: 502), 1)
        XCTAssertEqual(schedule.nextDelay(input(previous: 5, level: 5, picker: 3), now: 503), 6)
        XCTAssertEqual(schedule.nextDelay(input(previous: 5, level: 5, picker: 400), now: 900), 6)
    }

    func testManualRequestStartsAFastWindow() {
        var schedule = ProbeSchedule(pickLevels: [3])
        _ = schedule.nextDelay(input(previous: nil, level: 5), now: 0)
        XCTAssertEqual(schedule.nextDelay(input(previous: 5, level: 5), now: 300), 6)
        XCTAssertEqual(schedule.nextDelay(input(previous: 5, level: 5, manual: true), now: 306), 1)
        XCTAssertEqual(schedule.nextDelay(input(previous: 5, level: 5), now: 365), 1)
        XCTAssertEqual(schedule.nextDelay(input(previous: 5, level: 5), now: 366), 6)
    }

    func testLeavingTheGameClearsTheFastWindow() {
        var schedule = ProbeSchedule(pickLevels: [3])
        XCTAssertEqual(schedule.nextDelay(input(previous: nil, level: 1), now: 0), 1)
        XCTAssertNil(schedule.nextDelay(input(previous: 1, level: 1, inGame: false), now: 10))
        XCTAssertEqual(schedule.nextDelay(input(previous: 1, level: 1), now: 20), 6)
    }
}
