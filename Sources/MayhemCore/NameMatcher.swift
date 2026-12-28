import Foundation

public struct NameMatcher: Sendable {
    private struct Entry: Sendable {
        let augment: Augment
        let key: String
        let ocrKey: [Character]
    }

    private let entries: [Entry]
    private let byKey: [String: [Int]]
    private let byOCRKey: [String: [Int]]

    public let names: [String]

    public init(augments: [Augment]) {
        let entries = augments.compactMap { augment -> Entry? in
            let key = Self.normalise(augment.name)
            return key.isEmpty ? nil : Entry(augment: augment, key: key, ocrKey: Array(Self.ocrFold(key)))
        }
        self.entries = entries
        self.names = entries.map(\.augment.name)
        self.byKey = Dictionary(grouping: entries.indices, by: { entries[$0].key })
        self.byOCRKey = Dictionary(grouping: entries.indices, by: { String(entries[$0].ocrKey) })
    }

    public struct Match: Equatable, Sendable {
        public let augment: Augment
        public let similarity: Double
        public let edits: Double
        public let keyLength: Int

        public var isExact: Bool { edits == 0 }
    }

    public func match(_ text: String) -> Augment? {
        bestMatch(text)?.augment
    }

    public func bestMatch(_ text: String) -> Match? {
        let key = Self.normalise(text)
        if let exact = byKey[key] {
            return exact.count == 1 ? match(exact[0], edits: 0) : nil
        }
        let ocrKey = Self.ocrFold(key)
        if let folded = byOCRKey[ocrKey] {
            return folded.count == 1 ? match(folded[0], edits: Self.foldedEdits) : nil
        }
        return closest(to: Array(ocrKey))
    }

    /// The stricter of our rule and the upstream one: an exact name, or text of eight or more
    /// characters whose only name within one plain edit is the one our matcher also picked.
    func strictMatch(_ text: String) -> Match? {
        guard let match = bestMatch(text) else { return nil }
        if match.isExact { return match }
        let key = Array(Self.normalise(text))
        guard key.count >= WexiSlots.fuzzyMinimumLength else { return nil }
        let near = entries.filter { Self.editDistance(key, Array($0.key)) <= WexiSlots.fuzzyMaximumEdits }
        return near.count == 1 && near[0].augment.id == match.augment.id ? match : nil
    }

    static let foldedEdits = 0.5

    private func match(_ index: Int, edits: Double) -> Match {
        let length = entries[index].ocrKey.count
        return Match(augment: entries[index].augment, similarity: 1 - edits / Double(length), edits: edits, keyLength: length)
    }

    public static func normalise(_ text: String) -> String {
        let folded = text
            .replacingOccurrences(of: "|", with: "l")
            .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US"))
            .lowercased()
        return String(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) && $0.isASCII })
    }

    static func ocrFold(_ key: String) -> String {
        var folded = ""
        for character in key.replacingOccurrences(of: "rn", with: "m") {
            switch character {
            case "0": folded.append("o")
            case "1", "i": folded.append("l")
            case "5": folded.append("s")
            default: folded.append(character)
            }
        }
        return folded
    }

    static func allowedEdits(length: Int) -> Int {
        min(3, length / 7)
    }

    private func closest(to text: [Character]) -> Match? {
        var best: (index: Int, distance: Int)?
        var runnerUp = Int.max
        for (index, entry) in entries.enumerated() {
            let distance = Self.editDistance(text, entry.ocrKey)
            if let current = best, distance >= current.distance {
                runnerUp = min(runnerUp, distance)
            } else {
                runnerUp = best?.distance ?? runnerUp
                best = (index, distance)
            }
        }
        guard let best,
              best.distance <= Self.allowedEdits(length: entries[best.index].ocrKey.count),
              runnerUp > best.distance * 2
        else { return nil }
        return match(best.index, edits: Double(best.distance))
    }

    static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let substitution = previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)
                current[j] = min(substitution, previous[j] + 1, current[j - 1] + 1)
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }
}
