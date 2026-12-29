import Foundation
import MayhemCore

struct Offer: Decodable {
    let champion: String?
    let level: Int?
    let items: [String]?
    let augments: [String]
    let confirmed: [String]?
}

struct Output: Encodable {
    struct Candidate: Encodable {
        let note: String
        let source: NoteSource
        let kind: NoteKind?
        let generic: Bool
        let matchedTraits: Int
        let weight: Int
        let order: Int
    }

    struct Card: Encodable {
        let score: Int?
        let explanation: FitScore?
        let title: String
        let effect: String?
        let fit: String?
        let kind: NoteKind?
        let source: NoteSource
        let losingCandidates: [Candidate]?
    }

    let champion: String?
    let championLine: String?
    let cards: [Card]
    let builds: [BuildPath]
    let unmatched: [String]
}

do {
    let explain = CommandLine.arguments.contains("--explain")
    let store = try ContentStore.bundled()
    let matcher = NameMatcher(augments: store.augments)
    let fit = FitEngine(store: store)
    let engine = NoteEngine(store: store)
    let offers = try JSONDecoder().decode([Offer].self, from: FileHandle.standardInput.readDataToEndOfFile())

    let outputs = offers.map { offer -> Output in
        let matches = offer.augments.map { name in (name, store.augment(id: name) ?? matcher.match(name)) }
        let notes = engine.notes(champion: offer.champion, augmentIDs: matches.compactMap { $0.1?.id }, ownedItems: offer.items ?? [])
        let confirmed = Set((offer.confirmed ?? []).compactMap { name in
            store.augment(id: name)?.id ?? store.augments.first { $0.name == name }?.id
        })
        let scores = fit.scores(champion: offer.champion, candidates: notes.cards.map(\.augmentID),
                                items: offer.items ?? [], confirmed: confirmed)
        return Output(
            champion: offer.champion,
            championLine: notes.championLine,
            cards: notes.cards.map { card in
                let losing = engine.fitCandidates(champion: offer.champion, augmentID: card.augmentID).dropFirst().map {
                    Output.Candidate(
                        note: $0.note, source: $0.source, kind: $0.kind, generic: $0.generic,
                        matchedTraits: $0.matchedTraits, weight: $0.weight, order: $0.order
                    )
                }
                return Output.Card(
                    score: scores[card.augmentID]?.value, explanation: explain ? scores[card.augmentID] : nil,
                    title: card.title, effect: card.effect, fit: card.fit.first, kind: card.kind, source: card.source,
                    losingCandidates: explain ? Array(losing) : nil
                )
            },
            builds: notes.builds,
            unmatched: matches.filter { $0.1 == nil }.map(\.0)
        )
    }

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    FileHandle.standardOutput.write(try encoder.encode(outputs) + Data("\n".utf8))
} catch {
    FileHandle.standardError.write(Data("mayhem-sim: \(error)\n".utf8))
    exit(1)
}
