import XCTest
@testable import MayhemCore

/// A rerolled card whose new title gives no text line used to keep its old note for two further
/// readings (about 1.2 to 1.8 s). These tests pin the fix: the slot clears on the first reading
/// that shows different pixels, neighbours stay, and late readings never bring the old card back.
final class StaleNoteTests: XCTestCase {
    private let size = CGSize(width: 1280, height: 720)
    private let offer = ["Jeweled Gauntlet", "Eureka", "Mystic Punch"]
    private lazy var store = try! ContentStore.bundled()

    private func plain(_ value: UInt8) -> SlotPrint {
        SlotPrint(cells: [UInt8](repeating: value, count: SlotPrint.columns * SlotPrint.rows))
    }

    private func card(_ id: String, _ slot: Int) -> ReadCard {
        ReadCard(augmentID: id, box: CGRect(x: WexiSlots.centres[slot] - 0.05, y: 0.36, width: 0.1, height: 0.03), slot: slot)
    }

    private func full(_ ids: [String]) -> [SlotReading] {
        ids.enumerated().map { .matched(card($1, $0)) }
    }

    func testEmptySlotWithChangedPixelsClearsOnTheFirstReading() {
        var stable = StableCards()
        let same: [SlotPrint?] = [plain(20), plain(20), plain(20)]
        XCTAssertEqual(stable.observe(full(["a", "b", "c"]), exactTriple: true, prints: same).map(\.augmentID), ["a", "b", "c"])

        let rerolled: [SlotPrint?] = [plain(20), plain(90), plain(20)]
        let after = stable.observe([.matched(card("a", 0)), .empty, .matched(card("c", 2))], exactTriple: false, prints: rerolled)
        XCTAssertEqual(after.map(\.augmentID), ["a", "c"], "the old note must not outlive the first reading of a changed slot")
        XCTAssertEqual(after.map(\.slot), [0, 2], "neighbours keep their slots")
    }

    func testEmptySlotWithTheSamePixelsIsStillKeptBriefly() {
        var stable = StableCards()
        let same: [SlotPrint?] = [plain(20), plain(20), plain(20)]
        _ = stable.observe(full(["a", "b", "c"]), exactTriple: true, prints: same)
        let dropout: [SlotReading] = [.matched(card("a", 0)), .empty, .matched(card("c", 2))]
        for _ in 0..<StableCards.emptyReadingsKept {
            XCTAssertEqual(stable.observe(dropout, exactTriple: false, prints: same).count, 3, "one dropped text line is not a reroll")
        }
        XCTAssertEqual(stable.observe(dropout, exactTriple: false, prints: same).map(\.augmentID), ["a", "c"])
    }

    func testReadingsWithoutPrintsBehaveAsBefore() {
        var stable = StableCards()
        _ = stable.observe(full(["a", "b", "c"]), exactTriple: true)
        let dropout: [SlotReading] = [.matched(card("a", 0)), .empty, .matched(card("c", 2))]
        XCTAssertEqual(stable.observe(dropout, exactTriple: false).count, 3)
    }

    func testPrintFollowsTheCardThatIsConfirmedLater() {
        var stable = StableCards()
        _ = stable.observe(full(["a", "b", "c"]), exactTriple: true, prints: [plain(20), plain(20), plain(20)])
        let next: [SlotReading] = [.matched(card("a", 0)), .matched(card("d", 1)), .matched(card("c", 2))]
        let prints: [SlotPrint?] = [plain(20), plain(90), plain(20)]
        _ = stable.observe(next, exactTriple: false, prints: prints)
        XCTAssertEqual(stable.observe(next, exactTriple: false, prints: prints).map(\.augmentID), ["a", "d", "c"])
        // The new card's own pixels are now the reference: a dropout on them is not a change.
        let dropout: [SlotReading] = [.matched(card("a", 0)), .empty, .matched(card("c", 2))]
        XCTAssertEqual(stable.observe(dropout, exactTriple: false, prints: prints).count, 3)
    }

    func testPrintsSeparateTheSameTitleFromAnotherOrNone() {
        let first = SlotPrint.prints(of: MockPicker.render(.picker(names: offer), size: size))
        let again = SlotPrint.prints(of: MockPicker.render(.picker(names: offer), size: size))
        let other = SlotPrint.prints(of: MockPicker.render(.picker(names: ["Jeweled Gauntlet", "Typhoon", "Mystic Punch"]), size: size))
        let covered = SlotPrint.prints(of: MockPicker.render(.pickerUnreadable(names: offer, unreadable: 1), size: size))
        for slot in 0..<WexiSlots.count {
            XCTAssertEqual(first[slot]?.differs(from: again[slot]!), false)
        }
        XCTAssertEqual(first[1]?.differs(from: other[1]!), true, "a different title changes the print")
        XCTAssertEqual(first[1]?.differs(from: covered[1]!), true, "a covered title changes the print")
        XCTAssertEqual(first[0]?.differs(from: other[0]!), false, "the neighbours' prints do not move")
        XCTAssertEqual(first[2]?.differs(from: covered[2]!), false)
    }

    /// The whole path on pixels: a card whose title can no longer be read gives no text line at all,
    /// which is the case that used to stay on screen.
    func testCoveredRerollFromPixelsClearsOnTheFirstReading() async throws {
        let matcher = NameMatcher(augments: store.augments)
        let before = await CardReader.readDetailed(MockPicker.render(.picker(names: offer), size: size), matcher: matcher)
        let after = await CardReader.readDetailed(MockPicker.render(.pickerUnreadable(names: offer, unreadable: 1), size: size), matcher: matcher)
        let first = try XCTUnwrap(before.reading)
        let second = try XCTUnwrap(after.reading)
        XCTAssertEqual(second.slots[1], .empty, "the covered card reads as an empty slot, not as an unreadable one")

        var old = StableCards()
        _ = old.observe(first.slots, exactTriple: first.exactTriple)
        XCTAssertEqual(old.observe(second.slots, exactTriple: second.exactTriple).count, 3, "without prints the old note stays: the reported bug")

        var stable = StableCards()
        _ = stable.observe(first.slots, exactTriple: first.exactTriple, prints: first.prints)
        let shown = stable.observe(second.slots, exactTriple: second.exactTriple, prints: second.prints)
        XCTAssertEqual(shown.map(\.slot), [0, 2])
    }

    /// Timing through the tracker: probes every half second while the picker shows.
    func testStaleNoteLastsAtMostOneProbeAndLateReadingsDoNotRestoreIt() {
        var tracker = SessionTracker(pickLevels: [3, 7, 11, 15])
        let snapshot = GameSnapshot(gameMode: "KIWI", gameTime: 100, championName: "Ahri", rawChampionName: "", level: 3, items: [])
        func capture(_ output: SessionTracker.Output, file: StaticString = #filePath, line: UInt = #line) -> Int {
            XCTAssertNotNil(output.capture, "a capture was due", file: file, line: line)
            return output.capture ?? -1
        }
        func reading(_ slots: [SlotReading], exact: Bool, _ prints: [SlotPrint?]) -> PickerReading {
            var reading = PickerReading(slots: slots, exactTriple: exact, headingVisible: true)
            reading.prints = prints
            return reading
        }
        let same: [SlotPrint?] = [plain(20), plain(20), plain(20)]
        let changed: [SlotPrint?] = [plain(20), plain(90), plain(20)]

        var now: TimeInterval = 0
        let start = tracker.apiResult(LiveFetch(state: .inGame(snapshot), outcome: .ok, latencyMs: 3, trust: .loopbackOnly), now: now)
        let offered = tracker.reading(reading(full(["a", "b", "c"]), exact: true, same), generation: capture(start), now: now + 0.05)
        XCTAssertEqual(offered.offer?.augmentIDs, ["a", "b", "c"])
        let interval = try! XCTUnwrap(offered.nextProbeDelay)
        XCTAssertLessThanOrEqual(interval, 0.5, "the picker is probed at least twice a second")

        // The player rerolls the middle card just after that reading. A capture from before the
        // reroll is still in flight when the next one starts.
        now += 0.05 + interval
        let slow = capture(tracker.tick(now: now))
        now += SessionTracker.captureWatchdog
        let fresh = capture(tracker.tick(now: now))
        let rerolled: [SlotReading] = [.matched(card("a", 0)), .empty, .matched(card("c", 2))]
        let cleared = tracker.reading(reading(rerolled, exact: false, changed), generation: fresh, now: now + 0.05)
        XCTAssertEqual(cleared.offer?.augmentIDs, ["a", "c"], "cleared by the first reading after the reroll")
        XCTAssertEqual(cleared.offer?.unreadSlots, 1)

        let late = tracker.reading(reading(full(["a", "b", "c"]), exact: true, same), generation: slow, now: now + 0.1)
        XCTAssertEqual(late.offer?.augmentIDs, ["a", "c"], "an older capture that arrives late is thrown away")
        XCTAssertTrue(late.events.contains(.readingDiscarded(.stale)))

        // The new title becomes readable: two matching readings, about one probe apart.
        let next: [SlotReading] = [.matched(card("a", 0)), .matched(card("d", 1)), .matched(card("c", 2))]
        now += 0.05 + (cleared.nextProbeDelay ?? 0.5)
        let one = tracker.reading(reading(next, exact: false, changed), generation: capture(tracker.tick(now: now)), now: now + 0.05)
        XCTAssertEqual(one.offer?.augmentIDs, ["a", "c"], "never the old card while the new one is being confirmed")
        now += 0.05 + (one.nextProbeDelay ?? 0.5)
        let two = tracker.reading(reading(next, exact: false, changed), generation: capture(tracker.tick(now: now)), now: now + 0.05)
        XCTAssertEqual(two.offer?.augmentIDs, ["a", "d", "c"])
    }

    /// Cards in the game glow and shimmer. A small brightness drift over the whole title must not
    /// count as a new card, or a single missed reading would drop a note that is still right.
    func testShimmerIsNotAChangedCard() throws {
        let image = MockPicker.render(.picker(names: offer), size: size)
        let before = SlotPrint.prints(of: image)
        for drift in [-16, -8, 8, 16] {
            let after = SlotPrint.prints(of: try XCTUnwrap(Self.shifted(image, by: drift)))
            for slot in 0..<WexiSlots.count {
                XCTAssertEqual(before[slot]?.differs(from: after[slot]!), false, "drift \(drift), slot \(slot)")
            }
        }
        var stable = StableCards()
        _ = stable.observe(full(["a", "b", "c"]), exactTriple: true, prints: before)
        let glow = SlotPrint.prints(of: try XCTUnwrap(Self.shifted(image, by: 16)))
        let dropout: [SlotReading] = [.matched(card("a", 0)), .empty, .matched(card("c", 2))]
        XCTAssertEqual(stable.observe(dropout, exactTriple: false, prints: glow).count, 3)
    }

    /// The same picture, every pixel brighter or darker by `amount` of 255.
    private static func shifted(_ image: CGImage, by amount: Int) -> CGImage? {
        let space = CGColorSpaceCreateDeviceRGB()
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info
        ) else { return nil }
        let whole = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.draw(image, in: whole)
        context.setBlendMode(amount > 0 ? .plusLighter : .plusDarker)
        let level = CGFloat(abs(amount)) / 255
        let grey = amount > 0 ? level : 1 - level
        context.setFillColor(CGColor(red: grey, green: grey, blue: grey, alpha: 1))
        context.fill(whole)
        return context.makeImage()
    }
}

extension StaleNoteTests {
    func testChangedPixelsRemoveOldGradeWhileFuzzyReplacementIsPending() {
        var stable = StableCards()
        let start: [SlotPrint?] = [plain(20), plain(20), plain(20)]
        let changed: [SlotPrint?] = [plain(20), plain(90), plain(20)]
        _ = stable.observe(full(["a","b","c"]), exactTriple: true, prints: start)
        let next = full(["a","x","c"])
        XCTAssertEqual(stable.observe(next, exactTriple: false, prints: changed).map(\.slot), [0,2])
        XCTAssertEqual(stable.observe(next, exactTriple: false, prints: changed).map(\.augmentID), ["a","x","c"])
    }
}
