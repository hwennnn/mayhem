// Portions of this file are derived from Wexi-LoL
// https://github.com/Loeraw/Wexi-LoL
// revision 9d13d2cd95f41b6670bbe623002d71e17479de6d (2026-12-13)
// App/RiftCore/Recognition.swift (AugmentRecognition, StableCards) and
// App/RiftCore/GameFrameRecognition.swift (fastCardTitleLines).
//
// Changes from upstream: augment ids are strings and cards are `ReadCard` values;
// coordinates use a top-left origin; name matching is done by the caller and passed in
// as `exact`; the heading list is English only; a slot can be reported as unreadable,
// which clears it at once, and an empty slot is cleared after two further probes;
// the hidden-frame counter is left to `SessionTracker`.
//
// MIT License
//
// Copyright (c) 2026 Yi Fang
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.

import CoreGraphics
import Foundation

public enum WexiSlots {
    public static let count = 3
    public static let centres: [CGFloat] = [0.26, 0.50, 0.74]
    public static let boundaries: [CGFloat] = [0.38, 0.62]
    public static let horizontalRange: ClosedRange<CGFloat> = 0.12...0.88
    public static let titleBand = CGRect(x: 0.12, y: 0.28, width: 0.76, height: 0.24)
    public static let fullRowBand: ClosedRange<CGFloat> = 0.15...0.75
    public static let partialRowBand: ClosedRange<CGFloat> = 0.12...0.82
    public static let headingLimit: CGFloat = 0.75
    public static let rowTolerance: CGFloat = 0.045
    public static let fullRowSeparation: CGFloat = 0.13
    public static let partialRowSeparation: CGFloat = 0.12
    public static let minimumHeight: CGFloat = 0.008
    public static let minimumConfidence: Float = 0.5
    public static let fuzzyConfidence: Float = 0.65
    public static let fuzzyMinimumLength = 8
    public static let fuzzyMaximumEdits = 1
    public static let headings = [
        "Choose an Augment", "Select an Augment", "Choose your Augment", "Choose from 3 Augments!", "Choose from 4 Augments!",
    ]

    /// Not from upstream. How many cards an offer holds and where their titles sit. The real ARAM Mayhem
    /// picker offers four ("Choose from 4 Augments!"), with titles measured at these centres in a first game.
    public struct Layout: Equatable, Sendable {
        public let centres: [CGFloat]
        public var count: Int { centres.count }
        public var boundaries: [CGFloat] { (1..<centres.count).map { (centres[$0 - 1] + centres[$0]) / 2 } }

        public static let three = Layout(centres: WexiSlots.centres)
        public static let four = Layout(centres: [0.212, 0.404, 0.596, 0.788])

        public static func of(count: Int) -> Layout { count == four.count ? .four : .three }

        public func slot(forX x: CGFloat) -> Int? {
            guard WexiSlots.horizontalRange.contains(x) else { return nil }
            return boundaries.filter { x >= $0 }.count
        }
    }

    public static func slot(forX x: CGFloat) -> Int? {
        Layout.three.slot(forX: x)
    }

    public static func isHeading(_ text: String, midY: CGFloat) -> Bool {
        let text = NameMatcher.normalise(text)
        return midY < headingLimit && (headings.contains { text.contains(NameMatcher.normalise($0)) } || headingCount(text) != nil)
    }

    /// The number in "Choose from 4 Augments!", from already normalised text.
    static func headingCount(_ normalised: String) -> Int? {
        guard let range = normalised.range(of: "choosefrom"), normalised.contains("augment") else { return nil }
        return normalised[range.upperBound...].first.flatMap { Int(String($0)) }
    }

    /// The layout a heading on screen names, if any.
    static func layout(named lines: [(text: String, midY: CGFloat)]) -> Layout? {
        for line in lines where isHeading(line.text, midY: line.midY) {
            if let count = headingCount(NameMatcher.normalise(line.text)) { return .of(count: count) }
        }
        return nil
    }

    struct Title: Equatable {
        let id: String
        let box: CGRect
        let anchor: CGPoint
        let lineHeight: CGFloat
        let confidence: Float
        let exact: Bool
        let similarity: Double
    }

    /// Three distinct, separated titles at one height; failing that, an exact partial row
    /// (two or three titles, or a single one under a visible choice heading).
    static func row(_ titles: [Title], headingVisible: Bool, layout: Layout = .three) -> [Title] {
        let sized = titles.filter {
            $0.confidence >= minimumConfidence && horizontalRange.contains($0.anchor.x) && $0.lineHeight >= minimumHeight
                && ($0.exact || $0.confidence >= fuzzyConfidence)
        }
        let full = rows(sized.filter { fullRowBand.contains($0.anchor.y) }, sizes: layout.count...layout.count, separation: fullRowSeparation)
        if let full { return full }
        let exact = sized.filter { $0.exact && partialRowBand.contains($0.anchor.y) }
        return rows(exact, sizes: headingVisible ? 1...layout.count : 2...layout.count, separation: partialRowSeparation) ?? []
    }

    /// A full row for a layout, with no heading to go by.
    static func rows(_ candidates: [Title], layout: Layout) -> [Title] {
        rows(candidates, sizes: layout.count...layout.count, separation: fullRowSeparation) ?? []
    }

    private static func rows(_ candidates: [Title], sizes: ClosedRange<Int>, separation: CGFloat) -> [Title]? {
        var groups: [[String]: [Title]] = [:]
        for anchor in candidates {
            let row = candidates.filter { abs($0.anchor.y - anchor.anchor.y) < rowTolerance }.sorted { $0.anchor.x < $1.anchor.x }
            var unique: [Title] = []
            for title in row where !unique.contains(where: { $0.id == title.id }) {
                unique.append(title)
            }
            guard sizes.contains(unique.count),
                  (1..<unique.count).allSatisfy({ unique[$0].anchor.x - unique[$0 - 1].anchor.x > separation })
            else { continue }
            groups[unique.map(\.id)] = unique
        }
        return groups.count == 1 ? groups.values.first : nil
    }

    /// One title per column; when two land in a column the one nearer its centre stays.
    static func bySlot(_ titles: [Title], layout: Layout = .three) -> [Int: Title] {
        let centres = layout.centres
        var observed: [Int: Title] = [:]
        for title in titles {
            guard let slot = layout.slot(forX: title.anchor.x) else { continue }
            if let existing = observed[slot], abs(existing.anchor.x - centres[slot]) <= abs(title.anchor.x - centres[slot]) {
                continue
            }
            observed[slot] = title
        }
        return observed
    }
}

/// Keeps the three augment columns independent. A changed column is committed after two
/// matching readings, or at once for an exact three-card row.
///
/// Not from upstream: a column with no title line is kept for `emptyReadingsKept` further readings
/// only while its title area still looks the same. When the pixels there changed (`SlotPrint`),
/// the card is something else and the column clears at once.
public struct StableCards: Equatable, Sendable {
    public static let confirmations = 2
    public static let emptyReadingsKept = 2

    private struct Pending: Equatable {
        var id: String
        var count: Int
    }

    private var committed: [ReadCard?]
    private var pending: [Pending?]
    private var emptyReadings: [Int]
    private var prints: [SlotPrint?]

    public init(count: Int = WexiSlots.count) {
        committed = Array(repeating: nil, count: count)
        pending = Array(repeating: nil, count: count)
        emptyReadings = Array(repeating: 0, count: count)
        prints = Array(repeating: nil, count: count)
    }

    /// How many columns the offer being followed has.
    public var count: Int { committed.count }

    public var cards: [ReadCard] { committed.compactMap { $0 } }

    public mutating func reset() {
        self = StableCards()
    }

    public mutating func observe(_ slots: [SlotReading], exactTriple: Bool, prints seen: [SlotPrint?] = []) -> [ReadCard] {
        func print(_ slot: Int) -> SlotPrint? {
            seen.indices.contains(slot) ? seen[slot] : nil
        }
        // An offer with another number of cards is another offer: start again with that many columns.
        if slots.count != committed.count, slots.count >= 1 {
            self = StableCards(count: slots.count)
        }
        let count = committed.count
        let matched = slots.prefix(count).map { slot -> ReadCard? in
            if case let .matched(card) = slot { return card }
            return nil
        }
        if exactTriple, matched.count == count, Set(matched.compactMap { $0?.augmentID }).count == count {
            self = StableCards(count: count)
            committed = matched
            prints = (0..<count).map(print)
            return cards
        }

        for (slot, reading) in slots.prefix(count).enumerated() {
            switch reading {
            case .unreadable:
                committed[slot] = nil
                pending[slot] = nil
                emptyReadings[slot] = 0
                prints[slot] = nil
            case .empty:
                pending[slot] = nil
                emptyReadings[slot] += 1
                var changed = false
                if let before = prints[slot], let now = print(slot) {
                    changed = now.differs(from: before)
                }
                if changed || emptyReadings[slot] > Self.emptyReadingsKept {
                    committed[slot] = nil
                    prints[slot] = nil
                }
            case let .matched(card):
                emptyReadings[slot] = 0
                // A new, fuzzy title still needs confirmation. Changed pixels already
                // invalidate the old badge, even when OCR found a plausible replacement.
                if committed[slot]?.augmentID != card.augmentID,
                   let before = prints[slot], let now = print(slot), now.differs(from: before) {
                    committed[slot] = nil
                    prints[slot] = nil
                }
                if committed[slot]?.augmentID == card.augmentID {
                    committed[slot] = card
                    pending[slot] = nil
                    prints[slot] = print(slot) ?? prints[slot]
                } else if committed.enumerated().contains(where: { $0.offset != slot && $0.element?.augmentID == card.augmentID }) {
                    pending[slot] = nil
                } else {
                    pending[slot] = Pending(id: card.augmentID, count: pending[slot]?.id == card.augmentID ? pending[slot]!.count + 1 : 1)
                    if pending[slot]!.count >= Self.confirmations {
                        committed[slot] = card
                        pending[slot] = nil
                        prints[slot] = print(slot)
                    }
                }
            }
        }
        return cards
    }
}
