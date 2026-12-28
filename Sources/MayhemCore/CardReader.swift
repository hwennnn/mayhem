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

    public init(durationMs: Int, lineCount: Int, matchedSlots: Int, lowestSimilarity: Double?, unreadableSlots: Int = 0, headingVisible: Bool = false) {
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

public enum CardReader {
    public static let band = CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.75)

    public static func read(_ image: CGImage, matcher: NameMatcher) async -> PickerReading? {
        await readDetailed(image, matcher: matcher).reading
    }

    public static func readDetailed(_ image: CGImage, matcher: NameMatcher) async -> DetailedReading {
        let started = DispatchTime.now().uptimeNanoseconds
        let lines = await recognise(image, customWords: matcher.names + WexiSlots.headings, band: band)
        let found = picker(in: lines, matcher: matcher)
        var reading = found?.reading
        reading?.prints = SlotPrint.prints(of: image)
        return DetailedReading(
            reading: reading,
            stats: ReadStats(
                durationMs: Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000),
                lineCount: lines.count,
                matchedSlots: found?.reading.cards.count ?? 0,
                lowestSimilarity: found?.lowestSimilarity,
                unreadableSlots: found?.reading.unreadableSlots ?? 0,
                headingVisible: found?.reading.headingVisible ?? false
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
        let row = WexiSlots.row(titles(in: lines, matcher: matcher), headingVisible: headingVisible)
        guard let rowY = row.first?.anchor.y, let lineHeight = row.map(\.lineHeight).min() else { return nil }

        let bySlot = WexiSlots.bySlot(row)
        let slots = (0..<WexiSlots.count).map { slot -> SlotReading in
            if let title = bySlot[slot] {
                return .matched(ReadCard(augmentID: title.id, box: title.box, slot: slot))
            }
            let stray = lines.contains { line in
                WexiSlots.slot(forX: line.box.midX) == slot && abs(line.box.midY - rowY) < WexiSlots.rowTolerance
                    && line.box.height > lineHeight * 0.6 && !WexiSlots.isHeading(line.text, midY: line.box.midY)
                    && !row.contains { $0.box.intersects(line.box) }
            }
            return stray ? .unreadable : .empty
        }
        let exactTriple = bySlot.count == WexiSlots.count && row.count == WexiSlots.count && row.allSatisfy(\.exact)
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

    private static func wraps(_ upper: CGRect, into lower: CGRect) -> Bool {
        let gap = lower.minY - upper.maxY
        let lineHeight = min(upper.height, lower.height)
        let overlap = min(upper.maxX, lower.maxX) - max(upper.minX, lower.minX)
        return gap > -lineHeight * 0.3 && gap < lineHeight * 0.9
            && max(upper.height, lower.height) < lineHeight * 1.5
            && overlap > 0 && abs(upper.midX - lower.midX) < max(upper.width, lower.width) * 0.5
    }
}
