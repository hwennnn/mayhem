import Foundation

public enum NoteSource: String, Codable, Sendable {
    case pair, rule, none
}

public struct CardNote: Equatable, Sendable {
    public let augmentID: String
    public let title: String
    public let effect: String?
    public let fit: [String]
    public let kind: NoteKind?
    public let source: NoteSource

    public init(augmentID: String, title: String, effect: String?, fit: [String], kind: NoteKind? = nil, source: NoteSource? = nil) {
        self.augmentID = augmentID
        self.title = title
        self.effect = effect
        self.fit = fit
        self.kind = kind
        self.source = source ?? (fit.isEmpty ? .none : .rule)
    }
}

public struct OfferNotes: Equatable, Sendable {
    public let cards: [CardNote]
    public let builds: [BuildPath]
    public let championLine: String?
}

public struct FitCandidate: Equatable, Sendable {
    public let note: String
    public let kind: NoteKind?
    public let source: NoteSource
    public let generic: Bool
    public let matchedTraits: Int
    public let weight: Int
    public let order: Int
}

public struct NoteEngine: Sendable {
    public static let maxFitLines = 1
    public static let maxBuilds = 3

    private let store: ContentStore

    public init(store: ContentStore) {
        self.store = store
    }

    public func notes(champion: String?, augmentIDs: [String]) -> OfferNotes {
        notes(champion: champion, augmentIDs: augmentIDs, ownedItems: [])
    }

    public func notes(champion: String?, augmentIDs: [String], ownedItems: [String]) -> OfferNotes {
        let profile = champion.flatMap(store.champion(named:))
        let cards = augmentIDs.compactMap(store.augment(id:)).map { augment in
            let chosen = profile.flatMap { Self.ranked(candidates(for: augment, champion: $0)).first }
            return CardNote(
                augmentID: augment.id,
                title: augment.name,
                effect: augment.effect.flatMap(Self.allowed),
                fit: chosen.map { [$0.note] } ?? [],
                kind: chosen?.kind,
                source: chosen?.source ?? NoteSource.none
            )
        }
        return OfferNotes(
            cards: cards,
            builds: profile.map { Self.builds(for: $0, ownedItems: ownedItems) } ?? [],
            championLine: profile.flatMap(Self.championLine).flatMap(Self.allowed)
        )
    }

    /// Every fit line that applies, in rank order; the first one is the line shown on the card.
    public func fitCandidates(champion: String?, augmentID: String) -> [FitCandidate] {
        guard let profile = champion.flatMap(store.champion(named:)), let augment = store.augment(id: augmentID) else { return [] }
        return Self.ranked(candidates(for: augment, champion: profile))
    }

    static func championLine(for champion: ChampionProfile) -> String? {
        guard let damage = champion.damage, let range = champion.range else { return nil }
        var line = "\(champion.name): \(damage.rawValue) damage, \(range.rawValue)"
        if !champion.scalesWith.isEmpty {
            line += ", scales with \(champion.scalesWith.joined(separator: ", "))"
        }
        line += "."
        if let summary = champion.summary {
            line += " \(summary)"
        }
        return line
    }

    private func candidates(for augment: Augment, champion: ChampionProfile) -> [FitCandidate] {
        var found: [FitCandidate] = []
        if let pair = store.pairNote(championID: champion.id, augmentID: augment.id) {
            found.append(FitCandidate(note: pair.note, kind: pair.kind, source: .pair, generic: false, matchedTraits: 0, weight: 0, order: 0))
        }
        // A champion without a written profile has no traits, which would satisfy every "unless"-only rule.
        for (order, rule) in augment.rules.enumerated() where champion.hasProfile && rule.matches(champion.traits) {
            found.append(FitCandidate(
                note: rule.note, kind: rule.kind, source: .rule, generic: rule.isGeneric,
                matchedTraits: rule.when.count, weight: rule.weight, order: order
            ))
        }
        return found.filter { Self.allowed($0.note) != nil }
    }

    static func ranked(_ candidates: [FitCandidate]) -> [FitCandidate] {
        candidates.enumerated().sorted { a, b in
            let first = a.element
            let second = b.element
            if (first.source == .pair) != (second.source == .pair) { return first.source == .pair }
            if first.generic != second.generic { return !first.generic }
            if first.matchedTraits != second.matchedTraits { return first.matchedTraits > second.matchedTraits }
            if first.weight != second.weight { return first.weight > second.weight }
            return a.offset < b.offset
        }.map(\.element)
    }

    private static func builds(for champion: ChampionProfile, ownedItems: [String]) -> [BuildPath] {
        let shown = champion.builds.filter { build in
            ([build.name, build.when] + build.items).allSatisfy { allowed($0) != nil }
        }
        guard shown.count >= 2 else { return [] }
        let owned = Set(ownedItems.map(ContentStore.itemKey))
        let counted = shown.enumerated().map { index, build -> (index: Int, owned: Int, build: BuildPath) in
            let items = Array(build.items.prefix(BuildPath.shownItems))
            return (index, items.filter { owned.contains(ContentStore.itemKey($0)) }.count, BuildPath(name: build.name, when: build.when, items: items, core: build.core))
        }
        return counted.sorted { $0.owned != $1.owned ? $0.owned > $1.owned : $0.index < $1.index }.prefix(maxBuilds).map { entry in
            let reason = entry.owned > 0 ? "You own \(entry.owned) of \(entry.build.items.count)" : entry.build.when
            return BuildPath(name: entry.build.name, when: entry.build.when, items: entry.build.items, core: entry.build.core, reason: reason)
        }
    }

    private static func allowed(_ text: String) -> String? {
        DisplayGuard.violations(in: text).isEmpty ? text : nil
    }
}
