import Foundation

public final class ContentStore: Sendable {
    public let patch: String
    public let fetched: String
    public let augments: [Augment]
    public let champions: [ChampionProfile]
    public let items: [String]
    public let itemList: [Item]
    public let dataDragonVersion: String
    public let pickLevels: [Int]
    public let rerollTips: [String]
    public let champSelectHeadings: [ChampSelectHeading]
    let championMatcher: NameMatcher

    private let augmentsByID: [String: Augment]
    private let championsByKey: [String: ChampionProfile]
    private let pairs: [PairContent]
    private let pairNotes: [String: PairContent]
    private let itemIDs: [String: Int]
    private let loadProblems: [String]

    public static func bundled() throws -> ContentStore {
        func resource(_ name: String) throws -> Data {
            guard let url = Bundle.mayhemCore.url(forResource: name, withExtension: "json") else {
                throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: "\(name).json"])
            }
            return try Data(contentsOf: url)
        }
        return try ContentStore(
            base: resource("base"),
            augments: resource("augments"),
            champions: resource("champions"),
            pairs: resource("pairs"),
            tips: resource("tips"),
            client: resource("client")
        )
    }

    init(base: Data, augments: Data, champions: Data, pairs: Data, tips: Data, client: Data? = nil) throws {
        let decoder = JSONDecoder()
        let client = try client.map { try decoder.decode(ClientFile.self, from: $0) }
        let base = try decoder.decode(BaseFile.self, from: base)
        let augmentContent = try decoder.decode([String: AugmentContent].self, from: augments)
        let championContent = try decoder.decode([String: ChampionContent].self, from: champions)
        let pairs = try decoder.decode([PairContent].self, from: pairs)
        let tips = try decoder.decode(TipsFile.self, from: tips)
        var problems: [String] = []

        func traits(_ names: [String], in place: String) -> Set<Trait>? {
            let unknown = names.filter { Trait(rawValue: $0) == nil }
            problems += unknown.map { "\(place): unknown trait \"\($0)\"" }
            return unknown.isEmpty ? Set(names.compactMap(Trait.init(rawValue:))) : nil
        }

        self.augments = base.augments.map { entry in
            let content = augmentContent[entry.id]
            let rules = (content?.rules ?? []).enumerated().compactMap { index, rule -> FitRule? in
                let place = "augments.json \(entry.id) rule \(index + 1)"
                guard let when = traits(rule.when, in: place),
                      let unless = traits(rule.unless ?? [], in: place)
                else { return nil }
                let kind = rule.kind.flatMap(NoteKind.init(rawValue:))
                if let written = rule.kind, kind == nil {
                    problems.append("\(place): unknown kind \"\(written)\"")
                }
                if let weight = rule.weight, !(1...3).contains(weight) {
                    problems.append("\(place): weight must be 1, 2 or 3")
                }
                problems += Self.copyProblems(rule.note, limit: Self.fitLimit).map { "\(place): \($0)" }
                if when.isEmpty && unless.isEmpty {
                    problems.append("\(place): \"when\" and \"unless\" are both empty")
                }
                problems += DisplayGuard.violations(in: rule.note).map { "\(place): \($0)" }
                return FitRule(when: when, unless: unless, note: rule.note, kind: kind, weight: min(3, max(1, rule.weight ?? 1)))
            }
            return Augment(
                id: entry.id,
                name: entry.name,
                rarity: entry.rarity,
                effect: content?.effect,
                rules: rules,
                variantOnly: entry.variantOnly ?? false
            )
        }

        self.champions = base.champions.map { entry in
            guard let content = championContent[entry.id] else {
                return ChampionProfile(
                    id: entry.id, key: entry.key, name: entry.name, damage: nil, range: nil,
                    scalesWith: [], traits: [], summary: nil, role: nil, builds: [], hasProfile: false
                )
            }
            let place = "champions.json \(entry.id)"
            let damage = DamageType(rawValue: content.damage)
            let range = RangeType(rawValue: content.range)
            if damage == nil {
                problems.append("\(place): unknown damage \"\(content.damage)\"")
            }
            if range == nil {
                problems.append("\(place): unknown range \"\(content.range)\"")
            }
            let written = Set(content.traits.compactMap(Trait.init(rawValue:)))
            _ = traits(content.traits, in: place)
            return ChampionProfile(
                id: entry.id,
                key: entry.key,
                name: entry.name,
                damage: damage,
                range: range,
                scalesWith: content.scalesWith,
                traits: written.union([damage?.trait, range?.trait].compactMap { $0 }),
                summary: content.summary,
                role: content.role,
                builds: content.builds ?? [],
                hasProfile: true
            )
        }

        let augmentIDs = Set(base.augments.map(\.id))
        let championIDs = Set(base.champions.map(\.id))
        problems += augmentContent.keys.sorted().filter { !augmentIDs.contains($0) }
            .map { "augments.json: unknown augment id \"\($0)\"" }
        problems += championContent.keys.sorted().filter { !championIDs.contains($0) }
            .map { "champions.json: unknown champion id \"\($0)\"" }

        var pairNotes: [String: PairContent] = [:]
        for pair in pairs {
            let place = "pairs.json \(pair.champion) + \(pair.augment)"
            if !championIDs.contains(pair.champion) {
                problems.append("\(place): unknown champion id")
            }
            if !augmentIDs.contains(pair.augment) {
                problems.append("\(place): unknown augment id")
            }
            if let written = pair.kind, NoteKind(rawValue: written) == nil {
                problems.append("\(place): unknown kind \"\(written)\"")
            }
            if pairNotes.updateValue(pair, forKey: Self.pairKey(pair.champion, pair.augment)) != nil {
                problems.append("\(place): listed more than once")
            }
        }

        self.patch = base.patch
        self.fetched = base.fetched
        self.items = base.items.map(\.name)
        self.itemList = base.items
        self.dataDragonVersion = base.dataDragonVersion
        self.itemIDs = Dictionary(base.items.map { (Self.itemKey($0.name), $0.id) }, uniquingKeysWith: { first, _ in first })
        self.pickLevels = tips.pickLevels
        self.champSelectHeadings = client?.champSelectHeadings ?? []
        self.championMatcher = NameMatcher(augments: base.champions.map {
            Augment(id: $0.id, name: $0.name, rarity: .silver, effect: nil, rules: [], variantOnly: false)
        })
        self.rerollTips = tips.reroll
        self.augmentsByID = Dictionary(uniqueKeysWithValues: self.augments.map { ($0.id, $0) })
        var byKey: [String: ChampionProfile] = [:]
        for champion in self.champions {
            byKey[Self.championKey(champion.name)] = champion
            byKey[Self.championKey(champion.id)] = champion
        }
        self.championsByKey = byKey
        self.pairs = pairs
        self.pairNotes = pairNotes
        self.loadProblems = problems
    }

    public func augment(id: String) -> Augment? {
        augmentsByID[id]
    }

    public func champion(named name: String) -> ChampionProfile? {
        championsByKey[Self.championKey(name)]
    }

    /// The name to look this player's champion up by. `championName` follows the client's language and
    /// `rawChampionName` does not, so whichever one has notes wins, the language-independent one first.
    public func championName(of snapshot: GameSnapshot?) -> String? {
        guard let snapshot else { return nil }
        let names = [snapshot.rawChampionName, snapshot.championName].filter { !$0.isEmpty }
        return names.first { champion(named: $0) != nil } ?? names.last
    }

    func pairNote(championID: String, augmentID: String) -> (note: String, kind: NoteKind?)? {
        pairNotes[Self.pairKey(championID, augmentID)].map { ($0.note, $0.kind.flatMap(NoteKind.init(rawValue:))) }
    }

    public func itemID(named name: String) -> Int? {
        itemIDs[Self.itemKey(name)]
    }

    static func itemKey(_ name: String) -> String {
        let key = NameMatcher.normalise(name)
        return key.hasPrefix("the") ? String(key.dropFirst(3)) : key
    }

    public static let effectLimit = 90
    public static let fitLimit = 110
    public static let buildWhenLimit = 60
    public static let summaryLimit = 80
    public static let roleLimit = 40
    private static let filler = ["etc", "etc.", "and more", "and so on", "as well", "in general", "overall", "..."]

    static func copyProblems(_ text: String, limit: Int) -> [String] {
        var problems: [String] = []
        if text.count > limit {
            problems.append("\(text.count) characters, limit is \(limit)")
        }
        let lowered = text.lowercased()
        if text != text.trimmingCharacters(in: .whitespacesAndNewlines) || text.hasSuffix("\u{2026}")
            || filler.contains(where: { lowered.hasSuffix($0) || lowered.hasSuffix($0 + ".") }) {
            problems.append("ends with filler")
        }
        return problems
    }

    public func validate() -> [String] {
        var problems = loadProblems
        let itemNames = Set(items)

        func check(_ text: String?, _ place: String, limit: Int? = nil) {
            guard let text else { return }
            if let limit {
                problems += Self.copyProblems(text, limit: limit).map { "\(place): \($0)" }
            }
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                problems.append("\(place): empty text")
            }
            problems += DisplayGuard.violations(in: text).map { "\(place): \($0)" }
        }

        for augment in augments {
            check(augment.effect, "augments.json \(augment.id) effect", limit: Self.effectLimit)
        }

        for champion in champions where champion.hasProfile {
            let place = "champions.json \(champion.id)"
            check(champion.summary, "\(place) summary", limit: Self.summaryLimit)
            check(champion.role, "\(place) role", limit: Self.roleLimit)
            check(NoteEngine.championLine(for: champion), "\(place) champion line")
            if champion.builds.count == 1 {
                problems.append("\(place): only one build; write at least two or none")
            }
            for build in champion.builds {
                check(build.name, "\(place) build \"\(build.name)\" name")
                check(build.when, "\(place) build \"\(build.name)\" when", limit: Self.buildWhenLimit)
                if build.items.isEmpty {
                    problems.append("\(place) build \"\(build.name)\": no items")
                }
                if build.items.count > BuildPath.shownItems {
                    problems.append("\(place) build \"\(build.name)\": more than \(BuildPath.shownItems) items")
                }
                problems += build.items.filter { !itemNames.contains($0) }
                    .map { "\(place) build \"\(build.name)\": unknown item \"\($0)\"" }
            }
        }

        for pair in pairs {
            check(pair.note, "pairs.json \(pair.champion) + \(pair.augment)", limit: Self.fitLimit)
        }

        if pickLevels.isEmpty || pickLevels != pickLevels.sorted() || pickLevels.contains(where: { !(1...18).contains($0) }) {
            problems.append("tips.json: pickLevels must be ascending levels between 1 and 18")
        }
        if rerollTips.isEmpty {
            problems.append("tips.json: no reroll tips")
        }
        for (index, tip) in rerollTips.enumerated() {
            problems += DisplayGuard.violations(inRerollTip: tip).map { "tips.json reroll \(index + 1): \($0)" }
        }
        return problems
    }

    private static let rawNamePrefix = "game_character_displayname_"

    private static func championKey(_ name: String) -> String {
        var name = name
        if name.lowercased().hasPrefix(rawNamePrefix) {
            name.removeFirst(rawNamePrefix.count)
        }
        return NameMatcher.normalise(name)
    }

    private static func pairKey(_ championID: String, _ augmentID: String) -> String {
        "\(championID)\u{1F}\(augmentID)"
    }
}

private struct BaseFile: Decodable {
    struct AugmentEntry: Decodable {
        let id: String
        let name: String
        let rarity: Rarity
        let variantOnly: Bool?
    }

    struct ChampionEntry: Decodable {
        let id: String
        let key: Int?
        let name: String
    }

    let patch: String
    let dataDragonVersion: String
    let fetched: String
    let augments: [AugmentEntry]
    let champions: [ChampionEntry]
    let items: [Item]

    private enum CodingKeys: String, CodingKey {
        case patch, dataDragonVersion, fetched, augments, champions, items
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        patch = try container.decode(String.self, forKey: .patch)
        dataDragonVersion = try container.decodeIfPresent(String.self, forKey: .dataDragonVersion) ?? patch + ".1"
        fetched = try container.decode(String.self, forKey: .fetched)
        augments = try container.decode([AugmentEntry].self, forKey: .augments)
        champions = try container.decode([ChampionEntry].self, forKey: .champions)
        if let objects = try? container.decode([Item].self, forKey: .items) {
            items = objects
        } else {
            items = try container.decode([String].self, forKey: .items).enumerated().map { Item(id: $0, name: $1) }
        }
    }
}

private struct AugmentContent: Decodable {
    struct Rule: Decodable {
        let when: [String]
        let unless: [String]?
        let note: String
        let kind: String?
        let weight: Int?
    }

    let effect: String?
    let rules: [Rule]?
}

private struct ChampionContent: Decodable {
    let damage: String
    let range: String
    let scalesWith: [String]
    let traits: [String]
    let summary: String?
    let role: String?
    let builds: [BuildPath]?
}

private struct PairContent: Decodable, Sendable {
    let champion: String
    let augment: String
    let note: String
    let kind: String?
}

private struct TipsFile: Decodable {
    let pickLevels: [Int]
    let reroll: [String]
}

private struct ClientFile: Decodable {
    let champSelectHeadings: [ChampSelectHeading]
}
