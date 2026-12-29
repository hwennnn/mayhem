import CoreGraphics
import Foundation
import Vision

public struct ReadCard: Equatable, Sendable {
    public let augmentID: String
    public let box: CGRect
    public let slot: Int

    public init(augmentID: String, box: CGRect, slot: Int? = nil) {
        self.augmentID = augmentID
        self.box = box
        self.slot = slot ?? WexiSlots.slot(forX: box.midX) ?? (box.midX < 0.5 ? 0 : WexiSlots.count - 1)
    }
}

public enum SlotReading: Equatable, Sendable {
    case matched(ReadCard)
    case unreadable
    case empty
}

public struct PickerReading: Equatable, Sendable {
    public let cards: [ReadCard]
    public let slots: [SlotReading]
    public let exactTriple: Bool
    public let headingVisible: Bool
    /// What each slot's title area looked like in this frame; empty when the reading has no picture.
    public var prints: [SlotPrint?] = []

    public init(cards: [ReadCard]) {
        var slots = [SlotReading](repeating: .empty, count: WexiSlots.count)
        for card in cards where slots.indices.contains(card.slot) {
            slots[card.slot] = .matched(card)
        }
        self.init(slots: slots, exactTriple: cards.count == WexiSlots.count, headingVisible: false)
    }

    public init(slots: [SlotReading], exactTriple: Bool, headingVisible: Bool) {
        self.slots = slots
        self.cards = slots.compactMap { slot in
            if case let .matched(card) = slot { return card }
            return nil
        }
        self.exactTriple = exactTriple
        self.headingVisible = headingVisible
    }

    public var unreadableSlots: Int { slots.filter { $0 == .unreadable }.count }
}

public struct ReadStats: Equatable, Sendable {
    public let durationMs: Int
    public let lineCount: Int
    public let matchedSlots: Int
    public let lowestSimilarity: Double?
    public let unreadableSlots: Int
    public let headingVisible: Bool
    /// The item shop's own labels were on screen.
    public let shopOpen: Bool
    public let cleanExit: Bool

    public init(durationMs: Int, lineCount: Int, matchedSlots: Int, lowestSimilarity: Double?, unreadableSlots: Int = 0, headingVisible: Bool = false, shopOpen: Bool = false, cleanExit: Bool = false) {
        self.cleanExit = cleanExit
        self.shopOpen = shopOpen
        self.durationMs = durationMs
        self.lineCount = lineCount
        self.matchedSlots = matchedSlots
        self.lowestSimilarity = lowestSimilarity
        self.unreadableSlots = unreadableSlots
        self.headingVisible = headingVisible
    }
}

public struct DetailedReading: Equatable, Sendable {
    public let reading: PickerReading?
    public let stats: ReadStats
}

struct TextLine: Equatable {
    let text: String
    let box: CGRect
    var confidence: Float = 1
}

/// One recognised text line, for the opt-in field trace. Never part of the diagnostics log.
public struct TracedLine: Equatable, Sendable {
    public let text: String
    public let box: CGRect
    public let confidence: Float
    public let heading: Bool
}

/// What one reading saw, for the opt-in field trace: text lines in the card area and what each column gave.
public struct ReadTrace: Equatable, Sendable {
    /// Lines in the card-title area, and any picker heading. Everything else on screen is left out.
    public let lines: [TracedLine]
    /// All lines in the wider row area. Filled only when the picker heading or a card title was seen.
    public let rowLines: [TracedLine]
    public let totalLines: Int
    public let headingVisible: Bool
    /// Per column: an augment id, "unreadable" or "empty". Empty when no picker was found.
    public let slots: [String]
    public let secondLooks: [Int]
}

public enum CardReader {
    /// Lines kept for the trace when nothing says a picker is open: the title band, a little taller.
    static let traceBand = CGRect(x: 0.12, y: 0.22, width: 0.76, height: 0.36)

    static func trace(lines: [TextLine], found: Found?, secondLooks: [Int]) -> ReadTrace {
        func traced(_ line: TextLine) -> TracedLine {
            TracedLine(text: line.text, box: line.box, confidence: line.confidence, heading: WexiSlots.isHeading(line.text, midY: line.box.midY))
        }
        let all = lines.sorted { ($0.box.minY, $0.box.minX) < ($1.box.minY, $1.box.minX) }.map(traced)
        let heading = all.contains(where: \.heading)
        let near = all.filter { $0.heading || traceBand.contains(CGPoint(x: $0.box.midX, y: $0.box.midY)) }
        let rowBand = CGRect(x: 0.12, y: 0.15, width: 0.76, height: 0.6)
        let open = heading || found != nil
        let row = open ? all.filter { rowBand.contains(CGPoint(x: $0.box.midX, y: $0.box.midY)) } : []
        let slots = (found?.reading.slots ?? []).map { slot -> String in
            switch slot {
            case let .matched(card): return card.augmentID
            case .unreadable: return "unreadable"
            case .empty: return "empty"
            }
        }
        return ReadTrace(lines: near, rowLines: row, totalLines: all.count, headingVisible: heading, slots: slots, secondLooks: secondLooks)
    }

    public static let band = CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.75)

    /// The heading and the card titles with their tags, and none of the body text under them. Measured in real three-
    /// and four-card offers: heading at 29% down when it shows, titles at 40%, a wrapped second line and the tags just under.
    public static let titleStrip = CGRect(x: 0.12, y: 0.12, width: 0.76, height: 0.35)

    /// The shop's own labels, as real games showed them inside the strip: the "All Items" tab and the purchase button.
    static let shopLabels: Set<String> = ["allitems", "purchase", "purchasecomponents", "purchaseitem"]

    /// True when one of the item shop's labels stands alone on a line. The shop covers the middle of the screen,
    /// so this needs no knowledge of where the shop is drawn.
    static func showsShop(_ lines: [TextLine]) -> Bool {
        lines.contains { line in
            let text = NameMatcher.normalise(line.text)
            return line.confidence >= WexiSlots.minimumConfidence && (shopLabels.contains(text) || text.hasPrefix("sellsfor"))
        }
    }

    /// True when the strip holds a heading or at least one augment name.
    static func hintsAtPicker(_ lines: [TextLine], matcher: NameMatcher) -> Bool {
        lines.contains { WexiSlots.isHeading($0.text, midY: $0.box.midY) } || !titles(in: lines, matcher: matcher).isEmpty
    }

    /// True when every slot has a name and nothing else of a title's size stands on the titles' line.
    /// A title that was not recognised would otherwise let four cards pass for three.
    static func namesEveryCard(_ found: Found?, lines: [TextLine]) -> Bool {
        guard let found, !found.reading.slots.isEmpty else { return false }
        var boxes: [CGRect] = []
        for slot in found.reading.slots {
            guard case let .matched(card) = slot else { return false }
            boxes.append(card.box)
        }
        guard let rowY = boxes.map(\.midY).min(), let height = boxes.map(\.height).min() else { return false }
        return !lines.contains { line in
            // On the titles' own line: the tags sit a full line lower and are not cards.
            abs(line.box.midY - rowY) < height * 0.6 && line.box.height > height * 0.6
                && !WexiSlots.isHeading(line.text, midY: line.box.midY) && !boxes.contains { $0.intersects(line.box) }
        }
    }

    public static func read(_ image: CGImage, matcher: NameMatcher) async -> PickerReading? {
        await readDetailed(image, matcher: matcher).reading
    }

    /// `trace` is called once with what the reading saw. It is nil unless the field trace was switched on.
    public static func readDetailed(_ image: CGImage, matcher: NameMatcher, trace: (@Sendable (ReadTrace) -> Void)? = nil) async -> DetailedReading {
        let started = DispatchTime.now().uptimeNanoseconds
        // The whole band holds every card's body text, thirty lines or more, and recognising them takes seconds while
        // the game is drawing. The strip where the real game sets its titles holds a handful of lines. When that strip
        // alone names every card, that is the reading; anything less falls back to the whole band, as before.
        var lines = await recognise(image, customWords: matcher.names + WexiSlots.headings, band: titleStrip)
        var found = picker(in: lines, matcher: matcher)
        let shop = found == nil && Self.showsShop(lines)
        let needsWideRead = !Self.namesEveryCard(found, lines: lines) && Self.hintsAtPicker(lines, matcher: matcher)
        // Empty OCR can be a failed request. Allow sparse gameplay text but
        // reject a scoreboard, shop, heading or even one stray card title.
        let cleanExit = found == nil && !shop && (1...9).contains(lines.count)
            && !lines.contains { $0.text.contains("/") } && !needsWideRead
        // No augment name and no heading in the strip: no picker is open, and the whole band is not read at all.
        // During play that band holds chat, names and scores, and reading it held up the next frame for many seconds.
        if needsWideRead {
            lines = await recognise(image, customWords: matcher.names + WexiSlots.headings, band: band)
            found = picker(in: lines, matcher: matcher)
        }
        let again = slotsToReadAgain(lines: lines, found: found)
        defer { trace?(Self.trace(lines: lines, found: found, secondLooks: again)) }
        let layout = Self.layout(for: lines, found: found)
        for slot in again {
            let closer = await recognise(image, customWords: matcher.names, band: slotBand(slot, layout: layout))
            let candidate = replacing(lines, slot: slot, with: closer, layout: layout)
            let again = picker(in: candidate, matcher: matcher)
            if reads(again, moreThan: found) {
                lines = candidate
                found = again
            }
        }
        var reading = found?.reading
        let slotCount = reading?.slots.count ?? WexiSlots.count
        reading?.prints = SlotPrint.prints(of: image, count: slotCount)
        return DetailedReading(
            reading: reading,
            stats: ReadStats(
                durationMs: Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000),
                lineCount: lines.count,
                matchedSlots: found?.reading.cards.count ?? 0,
                lowestSimilarity: found?.lowestSimilarity,
                unreadableSlots: found?.reading.unreadableSlots ?? 0,
                headingVisible: found?.reading.headingVisible ?? false,
                shopOpen: shop, cleanExit: cleanExit && reading == nil
            )
        )
    }

    static func recognise(_ image: CGImage, customWords: [String], band: CGRect) async -> [TextLine] {
        let pixels = CGRect(
            x: (band.minX * CGFloat(image.width)).rounded(), y: (band.minY * CGFloat(image.height)).rounded(),
            width: (band.width * CGFloat(image.width)).rounded(), height: (band.height * CGFloat(image.height)).rounded()
        )
        guard let cropped = image.cropping(to: pixels) else { return [] }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = false
                request.recognitionLanguages = ["en-US"]
                request.customWords = customWords
                try? VNImageRequestHandler(cgImage: cropped).perform([request])
                let lines = (request.results ?? []).compactMap { observation -> TextLine? in
                    guard let candidate = observation.topCandidates(1).first else { return nil }
                    let box = observation.boundingBox
                    return TextLine(text: candidate.string, box: CGRect(
                        x: band.minX + box.minX * band.width, y: band.minY + (1 - box.maxY) * band.height,
                        width: box.width * band.width, height: box.height * band.height
                    ), confidence: candidate.confidence)
                }
                continuation.resume(returning: lines)
            }
        }
    }

    // MARK: Second look
    //
    // Reading the whole window at once sometimes garbles or drops one title over a busy background.
    // The same pixels read alone, one slot at a time, come back clean. The second look runs only while
    // the picker is open and a slot gave no name, and its result goes through the same row rules.

    /// Slots that gave no name although the picker is open.
    static func slotsToReadAgain(lines: [TextLine], found: Found?) -> [Int] {
        guard let found else {
            let heading = lines.contains { WexiSlots.isHeading($0.text, midY: $0.box.midY) }
            return heading ? Array(0..<layout(for: lines, found: nil).count) : []
        }
        return found.reading.slots.indices.filter { index in
            if case .matched = found.reading.slots[index] { return false }
            return true
        }
    }

    /// One slot's column across, the title band down.
    /// The layout the heading names; failing that, the one the reading was made with.
    static func layout(for lines: [TextLine], found: Found?) -> WexiSlots.Layout {
        WexiSlots.layout(named: lines.map { ($0.text, $0.box.midY) }) ?? .of(count: found?.reading.slots.count ?? WexiSlots.count)
    }

    static func slotBand(_ slot: Int, layout: WexiSlots.Layout = .three) -> CGRect {
        let range = WexiSlots.horizontalRange
        let edges: [CGFloat] = [range.lowerBound] + layout.boundaries + [range.upperBound]
        let band = WexiSlots.titleBand
        return CGRect(x: edges[slot], y: band.minY, width: edges[slot + 1] - edges[slot], height: band.height)
    }

    /// `lines` with one slot's title lines swapped for a closer reading of that slot.
    /// A closer line that touches the side of its band may be cut short, so it is left out.
    static func replacing(_ lines: [TextLine], slot: Int, with closer: [TextLine], layout: WexiSlots.Layout = .three) -> [TextLine] {
        let band = slotBand(slot, layout: layout)
        let margin = band.width * 0.02
        let whole = closer.filter { $0.box.minX > band.minX + margin && $0.box.maxX < band.maxX - margin }
        let kept = lines.filter { !band.contains(CGPoint(x: $0.box.midX, y: $0.box.midY)) }
        return kept + whole
    }

    /// True when `again` names more cards than `found` and loses none of them.
    static func reads(_ again: Found?, moreThan found: Found?) -> Bool {
        guard let again else { return false }
        let before = found?.reading.cards ?? []
        let after = again.reading.cards
        let kept = before.allSatisfy { card in
            after.contains { $0.augmentID == card.augmentID && $0.slot == card.slot }
        }
        return kept && after.count > before.count
    }

    struct Found: Equatable {
        let reading: PickerReading
        let lowestSimilarity: Double?
    }

    static func reading(in lines: [TextLine], matcher: NameMatcher) -> PickerReading? {
        picker(in: lines, matcher: matcher)?.reading
    }

    static func picker(in lines: [TextLine], matcher: NameMatcher) -> Found? {
        let lines = lines.sorted { $0.box.minY < $1.box.minY }
        let headingVisible = lines.contains { WexiSlots.isHeading($0.text, midY: $0.box.midY) }
        let found = titles(in: lines, matcher: matcher)
        // The heading says how many cards there are. Without one, three is tried first, then four.
        let named = WexiSlots.layout(named: lines.map { ($0.text, $0.box.midY) })
        var layout = named ?? .three
        var row = WexiSlots.row(found, headingVisible: headingVisible, layout: layout)
        if row.isEmpty, named == nil {
            layout = .four
            row = WexiSlots.rows(found.filter { WexiSlots.fullRowBand.contains($0.anchor.y) && $0.confidence >= WexiSlots.minimumConfidence }, layout: layout)
        }
        guard let rowY = row.first?.anchor.y, let lineHeight = row.map(\.lineHeight).min() else { return nil }

        let bySlot = WexiSlots.bySlot(row, layout: layout)
        let slots = (0..<layout.count).map { slot -> SlotReading in
            if let title = bySlot[slot] {
                return .matched(ReadCard(augmentID: title.id, box: title.box, slot: slot))
            }
            let stray = lines.contains { line in
                layout.slot(forX: line.box.midX) == slot && abs(line.box.midY - rowY) < WexiSlots.rowTolerance
                    && line.box.height > lineHeight * 0.6 && !WexiSlots.isHeading(line.text, midY: line.box.midY)
                    && !row.contains { $0.box.intersects(line.box) }
            }
            return stray ? .unreadable : .empty
        }
        let exactTriple = bySlot.count == layout.count && row.count == layout.count && row.allSatisfy(\.exact)
        return Found(
            reading: PickerReading(slots: slots, exactTriple: exactTriple, headingVisible: headingVisible),
            lowestSimilarity: bySlot.values.map(\.similarity).min()
        )
    }

    /// Single lines and wrapped names (two or three stacked lines in one column) that match an augment.
    /// A fuzzy match is kept only when both our matcher and the upstream one-typo rule accept it.
    static func titles(in lines: [TextLine], matcher: NameMatcher) -> [WexiSlots.Title] {
        var used = Set<Int>()
        var titles: [WexiSlots.Title] = []
        for length in [3, 2, 1] {
            for chain in chains(in: lines, length: length) where used.isDisjoint(with: chain) {
                let parts = chain.map { lines[$0] }
                guard let match = matcher.strictMatch(parts.map(\.text).joined(separator: " ")) else { continue }
                used.formUnion(chain)
                let box = parts.dropFirst().reduce(parts[0].box) { $0.union($1.box) }
                titles.append(WexiSlots.Title(
                    id: match.augment.id, box: box, anchor: CGPoint(x: box.midX, y: parts[0].box.midY),
                    lineHeight: parts.map(\.box.height).min()!, confidence: parts.map(\.confidence).min()!,
                    exact: match.isExact, similarity: match.similarity
                ))
            }
        }
        return titles
    }

    private static func chains(in lines: [TextLine], length: Int) -> [[Int]] {
        var chains = lines.indices.map { [$0] }
        for _ in 1..<length {
            chains = chains.flatMap { chain in
                lines.indices.filter { $0 > chain.last! && wraps(lines[chain.last!].box, into: lines[$0].box) }.map { chain + [$0] }
            }
        }
        return chains
    }

    static let wrapHeightRatio: CGFloat = 1.8

    private static func wraps(_ upper: CGRect, into lower: CGRect) -> Bool {
        let gap = lower.minY - upper.maxY
        let lineHeight = min(upper.height, lower.height)
        let overlap = min(upper.maxX, lower.maxX) - max(upper.minX, lower.minX)
        // A line with letters below the baseline ("Dawnbringer's") comes back up to 1.55 times as tall as
        // one without ("Resolve") at display scales of 1.5 and 1.6. Body text under a title is smaller still.
        return gap > -lineHeight * 0.3 && gap < lineHeight * 0.9
            && max(upper.height, lower.height) < lineHeight * wrapHeightRatio
            && overlap > 0 && abs(upper.midX - lower.midX) < max(upper.width, lower.width) * 0.5
    }
}
