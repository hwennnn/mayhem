import XCTest
@testable import MayhemCore

final class SessionTrackerTests: XCTestCase {
    private var tracker = SessionTracker(pickLevels: [3, 7, 11, 15])
    private var events: [DiagnosticEvent] = []
    private var lastCapture: Int?
    private var unanswered: Int?

    override func setUp() {
        tracker = SessionTracker(pickLevels: [3, 7, 11, 15])
        events = []
        lastCapture = nil
        unanswered = nil
    }

    private func keep(_ output: SessionTracker.Output) -> SessionTracker.Output {
        events += output.events
        lastCapture = output.capture ?? lastCapture
        unanswered = output.capture ?? unanswered
        return output
    }

    private func fail(_ reason: FailureReason, at now: TimeInterval) -> SessionTracker.Output {
        _ = keep(tracker.tick(now: now))
        let generation = unanswered ?? -1
        unanswered = nil
        return keep(tracker.captureFailed(reason, generation: generation, now: now + 0.1))
    }

    private func game(level: Int, time: Double, mode: String = "KIWI", at now: TimeInterval) -> SessionTracker.Output {
        let snapshot = GameSnapshot(gameMode: mode, gameTime: time, championName: "Ahri", rawChampionName: "game_character_displayname_Ahri", level: level, items: [])
        return keep(tracker.apiResult(LiveFetch(state: .inGame(snapshot), outcome: .ok, latencyMs: 4, trust: .loopbackOnly), now: now))
    }

    private func poll(_ outcome: APIOutcome, at now: TimeInterval) -> SessionTracker.Output {
        let state: GameState = outcome == .malformed || outcome == .httpError(404) ? .loading : .noGame
        return keep(tracker.apiResult(LiveFetch(state: state, outcome: outcome, latencyMs: 1), now: now))
    }

    /// One entry per slot: an id, nil for an empty slot, or "?" for an unreadable one.
    private func read(_ ids: [String?]?, exact: Bool = true, generation: Int, at now: TimeInterval) -> SessionTracker.Output {
        let reading = ids.map { ids in
            let slots = ids.enumerated().map { slot, id -> SlotReading in
                guard let id else { return .empty }
                let box = CGRect(x: WexiSlots.centres[slot] - 0.05, y: 0.36, width: 0.1, height: 0.03)
                return id == "?" ? .unreadable : .matched(ReadCard(augmentID: id, box: box, slot: slot))
            }
            return PickerReading(slots: slots, exactTriple: exact && !ids.contains { $0 == nil || $0 == "?" }, headingVisible: true)
        }
        if generation == unanswered {
            unanswered = nil
        }
        return keep(tracker.reading(reading, generation: generation, now: now))
    }

    /// Answers the capture that is due at `now` or already running.
    private func probe(_ ids: [String?]?, exact: Bool = true, at now: TimeInterval, file: StaticString = #filePath, line: UInt = #line) -> SessionTracker.Output {
        let due = keep(tracker.tick(now: now))
        guard let generation = unanswered else {
            XCTFail("no capture due at \(now)", file: file, line: line)
            return due
        }
        return read(ids, exact: exact, generation: generation, at: now + 0.2)
    }

    func testColdStartWithNoGameNeverProbes() {
        for now in stride(from: 0.0, to: 120, by: 5) {
            let output = poll(.refused, at: now)
            XCTAssertEqual(output.phase, .noGame)
            XCTAssertNil(output.offer)
            XCTAssertNil(output.capture)
            XCTAssertNil(output.nextProbeDelay)
        }
        XCTAssertNil(tracker.manualRead(now: 130).capture)
        XCTAssertNil(tracker.tick(now: 131).capture)
        XCTAssertEqual(events, [.api(outcome: .refused, latencyMs: 1, trust: nil)])
    }

    func testLoadingThenGameStartOpensTheFastWindow() {
        XCTAssertEqual(poll(.refused, at: 0).phase, .noGame)
        XCTAssertEqual(poll(.httpError(404), at: 2).phase, .loading)
        XCTAssertEqual(poll(.malformed, at: 4).phase, .loading)
        XCTAssertNil(tracker.tick(now: 5).capture)

        let started = game(level: 1, time: 0.5, at: 6)
        XCTAssertEqual(started.phase, .inGame)
        XCTAssertEqual(started.capture, 1)
        XCTAssertNil(started.offer)

        XCTAssertEqual(read(nil, generation: 1, at: 6.3).nextProbeDelay, ProbeSchedule.fastDelay)
        XCTAssertNil(tracker.tick(now: 6.6).capture)
        XCTAssertEqual(tracker.tick(now: 7.3).capture, 2)
        XCTAssertEqual(read(nil, generation: 2, at: 7.5).nextProbeDelay, ProbeSchedule.fastDelay)

        _ = game(level: 1, time: 61, at: 67)
        XCTAssertEqual(probe(nil, at: 67).nextProbeDelay, ProbeSchedule.slowDelay)
        XCTAssertEqual(events.filter { if case .phase = $0 { return true } else { return false } }, [
            .phase(from: .noGame, to: .loading), .phase(from: .loading, to: .inGame),
        ])
        XCTAssertTrue(events.contains(.gameMode(.kiwi)))
    }

    func testThreeOffersAtDifferentLevels() {
        _ = game(level: 1, time: 1, at: 0)
        _ = read(nil, generation: 1, at: 0.2)
        var now = 100.0
        var gameTime = 100.0
        let offers = [(3, ["a", "b", "c"]), (7, ["d", "e", "f"]), (11, ["a", "g", "h"])]

        for (level, ids) in offers {
            _ = game(level: level - 1, time: gameTime, at: now)
            XCTAssertEqual(probe(nil, at: now).nextProbeDelay, ProbeSchedule.slowDelay)

            let reached = game(level: level, time: gameTime + 6, at: now + 6)
            // Either a look starts at once (the quiet pace had one due) or the next one is at most a second away.
            XCTAssertTrue(reached.capture != nil || (reached.nextProbeDelay ?? 99) <= 1)
            let shown = probe(ids, at: now + 6.3)
            XCTAssertEqual(shown.phase, .picker)
            XCTAssertEqual(shown.offer?.augmentIDs, ids)
            XCTAssertEqual(shown.offer?.unreadSlots, 0)
            XCTAssertEqual(shown.nextProbeDelay, SessionTracker.offerDelay)

            XCTAssertEqual(probe(ids, at: now + 7.1).offer?.augmentIDs, ids)
            XCTAssertEqual(probe(nil, at: now + 7.9).offer?.augmentIDs, ids)
            let gone = probe(nil, at: now + 8.7)
            XCTAssertNil(gone.offer)
            XCTAssertEqual(gone.phase, .inGame)
            XCTAssertEqual(gone.nextProbeDelay, ProbeSchedule.fastDelay)

            now += 200
            gameTime += 200
        }
        XCTAssertEqual(events.filter { if case .overlay = $0 { return true } else { return false } }, [
            .overlay(shown: true, reason: .newOffer, cards: 3), .overlay(shown: false, reason: .cardsGone, cards: 0),
            .overlay(shown: true, reason: .newOffer, cards: 3), .overlay(shown: false, reason: .cardsGone, cards: 0),
            .overlay(shown: true, reason: .newOffer, cards: 3), .overlay(shown: false, reason: .cardsGone, cards: 0),
        ])
    }

    func testSingleCardRerollReplacesTheOfferAtOnce() {
        _ = game(level: 3, time: 50, at: 0)
        XCTAssertEqual(read(["a", "b", "c"], generation: 1, at: 0.2).offer?.augmentIDs, ["a", "b", "c"])
        let rerolled = probe(["a", "x", "c"], at: 1)
        XCTAssertEqual(rerolled.offer?.augmentIDs, ["a", "x", "c"])
        XCTAssertEqual(rerolled.events, [.overlay(shown: true, reason: .offerChanged, cards: 3)])
        XCTAssertEqual(probe(["c", "x", "a"], at: 2).offer?.augmentIDs, ["c", "x", "a"])
        XCTAssertEqual(probe(["c", "x", "a"], at: 3).events, [])
    }

    func testEmptySlotKeepsItsCardBrieflyAndUnreadableSlotClearsAtOnce() {
        _ = game(level: 3, time: 50, at: 0)
        _ = read(["a", "b", "c"], generation: 1, at: 0.2)
        XCTAssertEqual(probe(["a", nil, "c"], at: 1).offer?.augmentIDs, ["a", "b", "c"])
        XCTAssertEqual(probe(["a", nil, "c"], at: 2).offer?.augmentIDs, ["a", "b", "c"])
        let partial = probe(["a", nil, "c"], at: 3)
        XCTAssertEqual(partial.offer?.augmentIDs, ["a", "c"])
        XCTAssertEqual(partial.offer?.cards.map(\.slot), [0, 2])
        XCTAssertEqual(partial.offer?.unreadSlots, 1)
        XCTAssertEqual(partial.phase, .picker)

        let full = probe(["a", "b", "c"], at: 4)
        XCTAssertEqual(full.offer?.augmentIDs, ["a", "b", "c"])
        XCTAssertEqual(full.offer?.unreadSlots, 0)
        let unreadable = probe(["?", "b", "c"], at: 5)
        XCTAssertEqual(unreadable.offer?.augmentIDs, ["b", "c"])
        XCTAssertEqual(unreadable.events, [.overlay(shown: true, reason: .offerChanged, cards: 2)])
    }

    func testFuzzyOrPartialReadingsNeedTwoMatchingProbes() {
        _ = game(level: 3, time: 50, at: 0)
        let first = read(["a", "b", nil], generation: 1, at: 0.2)
        XCTAssertNil(first.offer)
        XCTAssertEqual(first.phase, .inGame)
        XCTAssertEqual(first.nextProbeDelay ?? 0, SessionTracker.offerDelay, accuracy: 0.001)
        let second = probe(["a", "b", nil], at: 0.8)
        XCTAssertEqual(second.offer?.augmentIDs, ["a", "b"])
        XCTAssertEqual(second.offer?.unreadSlots, 1)
        XCTAssertEqual(second.events, [.overlay(shown: true, reason: .newOffer, cards: 2), .phase(from: .inGame, to: .picker)])

        XCTAssertEqual(probe(["a", "b", "c"], exact: false, at: 1.5).offer?.augmentIDs, ["a", "b"])
        XCTAssertEqual(probe(["a", "b", "c"], exact: false, at: 2.2).offer?.augmentIDs, ["a", "b", "c"])
        XCTAssertEqual(probe(["a", "x", "c"], exact: false, at: 3).offer?.augmentIDs, ["a", "b", "c"])
        XCTAssertEqual(probe(["a", "x", "c"], exact: false, at: 3.8).offer?.augmentIDs, ["a", "x", "c"])
    }

    func testAllSlotsUnreadableHidesTheOfferButKeepsProbingFast() {
        _ = game(level: 3, time: 50, at: 0)
        _ = read(["a", "b", "c"], generation: 1, at: 0.2)
        let hidden = probe(["?", "?", "?"], at: 1)
        XCTAssertNil(hidden.offer)
        XCTAssertEqual(hidden.events, [.overlay(shown: false, reason: .cardsGone, cards: 0), .phase(from: .picker, to: .inGame)])
        XCTAssertEqual(hidden.nextProbeDelay, SessionTracker.offerDelay)
    }

    func testDelayedAndOutOfOrderReadingsNeverBringBackOldCards() {
        _ = game(level: 3, time: 50, at: 0)
        XCTAssertEqual(tracker.tick(now: 5.1).capture, 2)
        XCTAssertEqual(tracker.manualRead(now: 5.2).capture, 3)
        XCTAssertEqual(tracker.manualRead(now: 5.3).capture, 4)

        XCTAssertEqual(read(["new1", "new2", "new3"], generation: 3, at: 5.6).offer?.augmentIDs, ["new1", "new2", "new3"])
        let late = read(["old1", "old2", "old3"], generation: 2, at: 5.7)
        XCTAssertEqual(late.offer?.augmentIDs, ["new1", "new2", "new3"])
        XCTAssertEqual(late.events, [.readingDiscarded(.stale)])
        XCTAssertEqual(read(nil, generation: 1, at: 5.8).offer?.augmentIDs, ["new1", "new2", "new3"])
        XCTAssertEqual(read(["old1", "old2", "old3"], generation: 3, at: 5.9).offer?.augmentIDs, ["new1", "new2", "new3"])
        XCTAssertEqual(read(["newer1", "new2", "new3"], generation: 4, at: 6).offer?.augmentIDs, ["newer1", "new2", "new3"])
    }

    func testLostCaptureIsRetriedAfterTheWatchdog() {
        XCTAssertEqual(game(level: 1, time: 1, at: 0).capture, 1)
        XCTAssertNil(tracker.tick(now: 3).capture)
        XCTAssertEqual(tracker.tick(now: 4.9).nextProbeDelay ?? 0, 0.1, accuracy: 0.001)
        XCTAssertEqual(tracker.tick(now: 5).capture, 2)
    }

    func testShopAndCombatNegativesNeverShowAnOffer() {
        _ = game(level: 5, time: 300, at: 0)
        _ = read(nil, generation: 1, at: 0.2)
        var now = 1.5
        for step in 0..<60 {
            _ = game(level: 5, time: 300 + now, at: now)
            let output = step % 5 == 4 ? fail(.noWindow, at: now) : probe(nil, at: now)
            XCTAssertNil(output.offer)
            XCTAssertEqual(output.phase, .inGame)
            now += (output.nextProbeDelay ?? 6) + 0.25
        }
        XCTAssertFalse(events.contains { if case .overlay = $0 { return true } else { return false } })
    }

    func testCaptureFailuresHideTheOfferLikeNegativeReadings() {
        _ = game(level: 3, time: 50, at: 0)
        _ = read(["a", "b", "c"], generation: 1, at: 0.2)
        XCTAssertNotNil(fail(.captureFailed(-3801), at: 1).offer)
        let hidden = fail(.noWindow, at: 2)
        XCTAssertNil(hidden.offer)
        XCTAssertEqual(hidden.events, [.failure(.noWindow), .overlay(shown: false, reason: .cardsGone, cards: 0), .phase(from: .picker, to: .inGame)])
    }

    func testDisconnectInsideTheGraceWindowKeepsEverything() {
        _ = game(level: 3, time: 50, at: 0)
        _ = read(["a", "b", "c"], generation: 1, at: 0.2)
        for (now, outcome) in [(2.0, APIOutcome.timeout), (4.0, .malformed), (6.0, .refused), (9.9, .transportError(-1005))] {
            let output = poll(outcome, at: now)
            XCTAssertEqual(output.phase, .picker)
            XCTAssertEqual(output.offer?.augmentIDs, ["a", "b", "c"])
            XCTAssertEqual(output.snapshot?.level, 3)
            XCTAssertNotNil(output.nextProbeDelay)
        }
        XCTAssertEqual(read(["a", "b", "c"], generation: lastCapture ?? -1, at: 9.95).offer?.augmentIDs, ["a", "b", "c"])
        let back = game(level: 3, time: 62, at: 12)
        XCTAssertEqual(back.phase, .picker)
        XCTAssertEqual(back.offer?.augmentIDs, ["a", "b", "c"])
        XCTAssertEqual(poll(.timeout, at: 21).phase, .picker)
    }

    func testDisconnectBeyondTheGraceWindowEndsTheGame() {
        _ = game(level: 3, time: 50, at: 0)
        _ = read(["a", "b", "c"], generation: 1, at: 0.2)
        XCTAssertEqual(tracker.tick(now: 0.7).capture, 2)
        XCTAssertEqual(poll(.timeout, at: 5).phase, .picker)
        let ended = poll(.timeout, at: 10.5)
        XCTAssertEqual(ended.phase, .noGame)
        XCTAssertNil(ended.offer)
        XCTAssertNil(ended.snapshot)
        XCTAssertNil(ended.nextProbeDelay)
        XCTAssertNil(ended.capture)
        XCTAssertEqual(ended.events, [.overlay(shown: false, reason: .gameEnded, cards: 0), .phase(from: .picker, to: .noGame)])

        let late = read(["a", "b", "c"], generation: 2, at: 10.6)
        XCTAssertNil(late.offer)
        XCTAssertEqual(late.events, [.readingDiscarded(.noGame)])
        XCTAssertNil(tracker.manualRead(now: 11).capture)
    }

    func testGraceAlsoExpiresBetweenPolls() {
        _ = game(level: 3, time: 50, at: 0)
        _ = read(["a", "b", "c"], generation: 1, at: 0.2)
        _ = poll(.refused, at: 2)
        XCTAssertEqual(tracker.tick(now: 9).phase, .picker)
        XCTAssertEqual(tracker.tick(now: 10.1).phase, .noGame)
    }

    func testMatchEndThenNextGameHasNoStaleOffer() {
        _ = game(level: 15, time: 900, at: 0)
        _ = read(["a", "b", "c"], generation: 1, at: 0.2)
        XCTAssertEqual(tracker.tick(now: 0.7).capture, 2)
        _ = poll(.refused, at: 2)
        XCTAssertEqual(poll(.refused, at: 13).phase, .noGame)
        for now in stride(from: 15.0, to: 60, by: 5) {
            XCTAssertNil(poll(.refused, at: now).capture)
        }

        XCTAssertEqual(poll(.httpError(404), at: 60).phase, .loading)
        let next = game(level: 1, time: 0.3, at: 62)
        XCTAssertEqual(next.phase, .inGame)
        XCTAssertNil(next.offer)
        let generation = next.capture ?? -1
        XCTAssertGreaterThan(generation, 2)

        let stale = read(["a", "b", "c"], generation: 2, at: 62.1)
        XCTAssertNil(stale.offer)
        XCTAssertEqual(stale.events, [.readingDiscarded(.stale)])
        XCTAssertEqual(read(["x", "y", "z"], generation: generation, at: 62.3).offer?.augmentIDs, ["x", "y", "z"])
    }

    func testGameTimeJumpingBackwardsIsANewGame() {
        _ = game(level: 15, time: 900, at: 0)
        _ = read(["a", "b", "c"], generation: 1, at: 0.2)
        XCTAssertEqual(tracker.tick(now: 0.7).capture, 2)

        let restarted = game(level: 1, time: 2, at: 2)
        XCTAssertEqual(restarted.phase, .inGame)
        XCTAssertNil(restarted.offer)
        XCTAssertEqual(restarted.snapshot?.level, 1)
        XCTAssertEqual(restarted.events.first, .overlay(shown: false, reason: .newGame, cards: 0))
        let generation = restarted.capture ?? -1
        XCTAssertNil(read(["a", "b", "c"], generation: 2, at: 2.1).offer)
        XCTAssertEqual(read(nil, generation: generation, at: 2.3).nextProbeDelay, ProbeSchedule.fastDelay)
    }

    /// After a reconnect the game clock can step back a little. That is the same game.
    func testSmallClockStepBackKeepsTheOffer() {
        _ = game(level: 7, time: 600, at: 0)
        XCTAssertEqual(read(["a", "b", "c"], generation: 1, at: 0.2).offer?.augmentIDs, ["a", "b", "c"])
        let resynced = game(level: 7, time: 598.5, at: 2)
        XCTAssertEqual(resynced.phase, .picker)
        XCTAssertEqual(resynced.offer?.augmentIDs, ["a", "b", "c"])
        XCTAssertEqual(resynced.events, [])
        XCTAssertNil(game(level: 1, time: 598.5 - SessionTracker.rewindMeansNewGame - 1, at: 4).offer, "a larger step is another game")
    }

    func testTimeoutsAndMalformedPayloadsBeforeAnyGame() {
        XCTAssertEqual(poll(.timeout, at: 0).phase, .noGame)
        XCTAssertEqual(poll(.malformed, at: 2).phase, .loading)
        XCTAssertEqual(poll(.transportError(-1200), at: 4).phase, .noGame)
        XCTAssertEqual(poll(.timeout, at: 6).phase, .noGame)
        XCTAssertNil(tracker.tick(now: 7).capture)
        XCTAssertNil(read(["a", "b", "c"], generation: 1, at: 8).offer)
        XCTAssertEqual(events.filter { if case .api = $0 { return true } else { return false } }.count, 4)
    }

    func testClassicModeNeverProbes() {
        for (index, now) in stride(from: 0.0, to: 300, by: 2).enumerated() {
            let output = game(level: 1 + index / 10, time: now + 1, mode: "CLASSIC", at: now)
            XCTAssertEqual(output.phase, .inGame)
            XCTAssertNil(output.capture)
            XCTAssertNil(output.nextProbeDelay)
        }
        XCTAssertNil(tracker.manualRead(now: 301).capture)
        let forced = read(["a", "b", "c"], generation: 1, at: 302)
        XCTAssertNil(forced.offer)
        XCTAssertEqual(forced.events, [.readingDiscarded(.modeGated)])
        XCTAssertTrue(events.contains(.gameMode(.classic)))
    }

    func testOtherModesProbe() {
        for mode in ["KIWI", "ARAM", "CHERRY", "SOMETHINGNEW", ""] {
            var tracker = SessionTracker(pickLevels: [3])
            let snapshot = GameSnapshot(gameMode: mode, gameTime: 1, championName: "", rawChampionName: "", level: 1, items: [])
            XCTAssertEqual(tracker.apiResult(LiveFetch(state: .inGame(snapshot), outcome: .ok), now: 0).capture, 1, mode)
        }
    }

    func testManualReadCapturesNowAndOpensTheFastWindow() {
        _ = game(level: 5, time: 300, at: 0)
        _ = read(nil, generation: 1, at: 0.2)
        _ = game(level: 5, time: 400, at: 100)
        XCTAssertEqual(probe(nil, at: 100).nextProbeDelay, ProbeSchedule.slowDelay)
        let manual = keep(tracker.manualRead(now: 102))
        XCTAssertNotNil(manual.capture)
        XCTAssertEqual(read(nil, generation: manual.capture!, at: 102.2).nextProbeDelay, ProbeSchedule.fastDelay)
        XCTAssertEqual(probe(nil, at: 161).nextProbeDelay, ProbeSchedule.fastDelay)
        XCTAssertEqual(probe(nil, at: 162.5).nextProbeDelay, ProbeSchedule.slowDelay)
    }
}

extension SessionTrackerTests {
    func testVisibleOfferGetsOneEarlyRetryAndRejectsTheTimedOutResult() throws {
        _ = game(level: 3, time: 50, at: 0)
        _ = read(["a","b","c"], generation: 1, at: 0.1)
        let original = try XCTUnwrap(tracker.tick(now: 0.5).capture)
        XCTAssertNil(tracker.tick(now: 1.2).capture)
        let retry = try XCTUnwrap(tracker.tick(now: 1.31).capture)
        XCTAssertEqual(read(["a","x","c"], generation: original, at: 1.4).events, [.readingDiscarded(.stale)])
        XCTAssertNil(tracker.tick(now: 2.2).capture)
        XCTAssertEqual(read(["a","y","c"], generation: retry, at: 2.3).offer?.augmentIDs, ["a","y","c"])
    }
}

extension SessionTrackerTests {
    func testPickLevelInterruptsQuietRest() {
        _ = game(level: 2, time: 1, at: 0)
        _ = read(nil, generation: 1, at: 0.2)
        XCTAssertEqual(probe(nil, at: 80).nextProbeDelay, ProbeSchedule.slowDelay)
        XCTAssertNotNil(game(level: 3, time: 82, at: 80.25).capture)
        XCTAssertNil(game(level: 3, time: 83, at: 80.26).capture)
    }
}
