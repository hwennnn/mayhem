import Foundation

public enum Rarity: String, Codable, Sendable {
    case silver, gold, prismatic, event
}

public enum Trait: String, CaseIterable, Sendable {
    case melee, ranged, physical, magic, mixedDamage
    case autoAttacker, onHit, crit, abilityPower, attackDamage, healthScaling
    case tank, healer, shielder
    case dashes, immobile, poke, burst, sustainedDamage, crowdControl, stealth, summons
    case manaless, energy, stacking, ultReliant, lowCooldowns
    case areaDamage, damageOverTime, executes, longRange, shortRange
}

public enum DamageType: String, Sendable {
    case physical, magic, mixed

    var trait: Trait {
        switch self {
        case .physical: return .physical
        case .magic: return .magic
        case .mixed: return .mixedDamage
        }
    }
}

public enum RangeType: String, Sendable {
    case melee, ranged

    var trait: Trait {
        switch self {
        case .melee: return .melee
        case .ranged: return .ranged
        }
    }
}

public enum NoteKind: String, Codable, Sendable {
    case synergy, tradeoff, conflict
}

public struct FitRule: Equatable, Sendable {
    public static let genericTraits: Set<Trait> = [.melee, .ranged, .physical, .magic]

    public let when: Set<Trait>
    public let unless: Set<Trait>
    public let note: String
    public let kind: NoteKind?
    public let weight: Int

    public init(when: Set<Trait>, unless: Set<Trait> = [], note: String, kind: NoteKind? = nil, weight: Int = 1) {
        self.when = when
        self.unless = unless
        self.note = note
        self.kind = kind
        self.weight = weight
    }

    /// A rule with no `when`, or whose only condition is one broad trait, loses to any more specific rule.
    public var isGeneric: Bool {
        when.isEmpty || (when.count == 1 && when.isSubset(of: Self.genericTraits))
    }

    public func matches(_ traits: Set<Trait>) -> Bool {
        !(when.isEmpty && unless.isEmpty) && when.isSubset(of: traits) && unless.isDisjoint(with: traits)
    }
}

public struct Augment: Equatable, Sendable {
    public let id: String
    public let name: String
    public let rarity: Rarity
    public let effect: String?
    public let rules: [FitRule]
    public let variantOnly: Bool
}

public struct Item: Equatable, Codable, Sendable {
    public let id: Int
    public let name: String
}

public struct BuildPath: Equatable, Codable, Sendable {
    public static let shownItems = 4

    public let name: String
    public let when: String
    public let items: [String]
    public let core: Bool?
    public let reason: String?

    public init(name: String, when: String, items: [String], core: Bool? = nil, reason: String? = nil) {
        self.name = name
        self.when = when
        self.items = items
        self.core = core
        self.reason = reason
    }
}

public struct ChampionProfile: Equatable, Sendable {
    public let id: String
    public let key: Int?
    public let name: String
    public let damage: DamageType?
    public let range: RangeType?
    public let scalesWith: [String]
    public let traits: Set<Trait>
    public let summary: String?
    public let role: String?
    public let builds: [BuildPath]
    public let hasProfile: Bool
}
