import Foundation

/// A relative mechanical fit, never an outcome estimate. Components are exposed only for offline review.
public struct FitScore: Encodable, Equatable, Sendable {
    public let value: Int
    public let limited: Bool
    public let kit: Int
    public let baseline: Int
    public let context: Int
    public let reason: String?
}

/// Immutable after launch. No provider, file access or mutable session state in scores().
public struct FitEngine: Sendable {
    struct Index: Decodable, Sendable {
        struct Item: Decodable, Sendable {
            let tags: [String]
            let crit: Int
        }
        let patch: String
        let version: String
        let kit: [String: [String: Int]]
        let items: [Int: Item]
        let noMana: Set<String>
        let mana: Set<String>
        let candidates: [String]

        func valid(for store: ContentStore) -> Bool {
            let ids = Set(store.augments.map(\.id))
            let champions = Set(store.champions.map(\.id))
            let tags: Set<String> = ["ap", "ad", "health", "mana", "armor", "resist", "hit", "speed", "burn"]
            guard noMana.isSubset(of: champions), noMana.isDisjoint(with: mana) else { return false }
            return patch == store.patch && version == store.dataDragonVersion
                && candidates == ids.sorted() && Set(kit.keys) == champions && mana.isSubset(of: champions)
                && Set(items.keys) == Set(store.itemList.map(\.id))
                && kit.values.allSatisfy { $0.allSatisfy { ids.contains($0.key) && (-1...1).contains($0.value) } }
                && items.values.allSatisfy { item in
                    (0...100).contains(item.crit) && item.tags.allSatisfy { tags.contains($0) || ids.contains($0) }
                }
        }
    }

    private let index: Index?
    private let store: ContentStore
    public var available: Bool { index != nil }

    public init(store: ContentStore) {
        let url = Bundle.mayhemCore.url(forResource: "fit", withExtension: "json")
        self.init(store: store, data: url.flatMap { try? Data(contentsOf: $0) })
    }

    init(store: ContentStore, data: Data?) {
        self.store = store
        let decoded = data.flatMap { try? JSONDecoder().decode(Index.self, from: $0) }
        index = decoded?.valid(for: store) == true ? decoded : nil
    }

    public func scores(champion: String?, candidates: [String], itemIDs: [Int] = [],
                       items: [String] = [], confirmed: Set<String> = [],
                       grades: [String: AugmentRating] = [:], overall: [String: AugmentRating] = [:]) -> [String: FitScore] {
        guard let index, let profile = champion.flatMap(store.champion(named:)),
              let kit = index.kit[profile.id] else { return [:] }
        var signals = Signals()
        let owned = Set(itemIDs.prefix(12)).union(items.prefix(12).compactMap(store.itemID(named:)))
        for id in owned {
            guard let item = index.items[id] else { continue }
            signals.owned.insert(id)
            signals.tags.formUnion(item.tags)
            signals.crit += item.crit
        }
        let picks = confirmed.filter { store.augment(id: $0) != nil }
        signals.include(picks)
        if index.mana.contains(profile.id) { signals.hasMana = true }
        if index.noMana.contains(profile.id) { signals.hasMana = false }
        // These kits change crit conversion or overflow. Do not assume a standard cap.
        signals.standardCrit = !["Yasuo", "Yone", "Senna", "Jhin", "Tryndamere"].contains(profile.id)
        var result: [String: FitScore] = [:]
        for id in candidates where store.augment(id: id) != nil {
            let own = grades[id]?.grade
            let prior = own ?? overall[id]?.grade
            let lift = prior.map { $0.rank - 2 } ?? 0
            // Overall evidence only moves the extremes one step. Never use table position.
            let baseline = own == nil ? lift / 2 : lift
            let kitFit = kit[id] ?? 0
            let (delta, reason) = signals.adjustment(id)
            let raw = 5 + baseline + kitFit + delta
            let value = delta == -4 ? min(2, raw) : raw
            let limited = kitFit == 0 && delta == 0 && (own == nil || baseline == 0)
            result[id] = FitScore(value: min(10, max(0, value)), limited: limited,
                                  kit: kitFit, baseline: baseline, context: delta, reason: reason)
        }
        return result
    }
}

private struct Signals {
    var owned = Set<Int>()
    var tags = Set<String>()
    var hasMana: Bool?
    var standardCrit = true
    var crit = 0
    var picks = Set<String>()
    static let ultimate: Set<String> = [
        "ARAM_CantTouchThis", "ARAM_FeyMagic", "ARAM_ItsKillingTime", "ARAM_StuckInHereWithMe",
        "ARAM_UltimateRevolution", "ARAM_UltimateUnstoppable", "UltimateAwakening", "UltimateRecursion",
        "FinalForm", "ArcaneAxiom", "GoH_PentakillAug_R",
    ]

    mutating func include(_ confirmed: Set<String>) {
        picks = confirmed
        if confirmed.contains("ARAM_Zealot") { tags.insert("speed") }
        for pick in confirmed {
            switch pick {
            case "ARAM_ItsCritical": crit += 50
            case "ARAM_CriticalHealing", "ARAM_DoubleTap", "ARAM_JeweledGauntlet", "ARAM_SoulSiphon",
                 "CriticalRhythm", "ARAM_Zealot", "ARAM_Vulnerability", "Twinfire": crit += 25
            case "JeweledBracelet", "ARAM_TankItOrLeaveIt": crit += 25
            case "HeavyIsTheCrown": tags.formUnion(["ap", "ad", "speed"])
            case "ARAM_DrawYourSword": tags.formUnion(["ad", "health", "speed"])
            case "ARAM_WitchfulThinking", "LichBrain": tags.insert("ap")
            case "ARAM_CelestialBody", "ARAM_Goliath": tags.insert("health")
            case "ARAM_Recursion", "InfiniteRecursion": tags.insert("haste")
            case "ARAM_Deft", "ARAM_DualWield", "Upgrade_SwordOfBlossom": tags.insert("speed")
            case "ARAM_EtherealWeapon": tags.insert("spellHit")
            case "ARAM_HeavyHitter", "ARAM_Marksmage", "ARAM_Firebrand", "ARAM_Juiced", "ARAM_MysticPunch": tags.insert("hit")
            case "ARAM_InfernalConduit": tags.insert("burn")
            case "MysticGuard": tags.insert("resist")
            case "Fortified": tags.insert("armor")
            default: break
            }
        }
    }

    /// One strongest applicable interaction. Redundant sources never stack points.
    func adjustment(_ id: String) -> (Int, String?) {
        if picks.contains(id) { return (-2, "Already confirmed") }
        if (Self.ultimate.contains(id) && picks.contains("ARAM_BacktoBasics"))
            || (id == "ARAM_BacktoBasics" && !picks.isDisjoint(with: Self.ultimate)) {
            return (-4, "Ultimate disabled")
        }
        if tags.contains(id) { return (3, "Required item owned") }
        let itemDamage = !owned.isDisjoint(with: [2503, 6653, 3115])
        switch id {
        case "ARAM_Quest_SteelYourHeart":
            if owned.contains(3084) { return (1, "Heartsteel owned, stacks unknown") }
        case "ARAM_Quest_WoogletsWitchcap", "ARAM_Quest_VoidImmolation", "Quest_UltraHydra":
            let needs: Set<Int> = id == "Quest_UltraHydra" ? [3748, 3074, 6698]
                : id == "ARAM_Quest_VoidImmolation" ? [6664, 3068] : [3089, 3157]
            let count = owned.intersection(needs).count
            if count == needs.count { return (3, "All quest items owned") }
            if count > 0 { return (1, "Partial quest inventory") }
        case "ARAM_ApexInventor":
            if !owned.isDisjoint(with: [3157, 3152, 3107, 3190, 3140]) { return (2, "Item active cooldown") }
        case "ForgedByTheMaster":
            if itemDamage { return (2, "Item damage amplified") }
            if !picks.isDisjoint(with: ["ARAM_HeavyHitter", "ARAM_Marksmage", "ARAM_LightemUp", "ARAM_Juiced"]) {
                return (2, "Augment damage amplified")
            }
        case "ARAM_ADAPt", "TickleMonster":
            if tags.contains("ad") && !picks.contains("ARAM_ADAPt") { return (2, "Attack damage conversion") }
        case "ARAM_escAPADe":
            if tags.contains("ap") { return (2, "Ability power conversion") }
        case "ARAM_TankItOrLeaveIt":
            if crit >= 25 { return (1, "Reaches the defensive critical chance cap") }
        case "BigShot":
            if tags.contains("speed") && !picks.contains("ARAM_Purist_Caster") { return (2, "Attack speed conversion") }
        case "ARAM_Eureka", "ARAM_BigBrain", "ARAM_Marksmage", "WarlockJuicebox", "ARAM_Zealot":
            if picks.contains("ARAM_escAPADe") { return (-4, "Ability power converted away") }
            if tags.contains("ap") { return (2, "Ability power scaling") }
        case "ARAM_BluntForce":
            if picks.contains("ARAM_ADAPt") { return (-3, "Bonus attack damage converted away") }
            if tags.contains("ad") { return (2, "Attack damage multiplier") }
        case "ARAM_HeavyHitter", "ARAM_SlimeTime", "PressureCooker", "FinalForm", "ARAM_DawnbringersResolve", "LichBrain", "ARAM_Goliath":
            if picks.contains("GiftoftheDrowned") { return (-3, "Bonus health converted away") }
            if picks.contains("GlassCannon") && id != "LichBrain" { return (-2, "Reduced max health") }
            if tags.contains("health") { return (2, "Health scaling") }
        case "ARAM_Overflow", "ARAM_MindtoMatter", "ARAM_Juiced", "DoubleTime", "BlueBarrier":
            if hasMana == false { return (-4, "No mana pool") }
            guard hasMana == true else { break }
            if id != "BlueBarrier", tags.contains("mana"), !picks.contains("NoManaNoProblem") {
                return (2, "Mana scaling")
            }
        case "NoManaNoProblem":
            if tags.contains("mana") { return (2, "Item mana conversion") }
        case "ArmoredImpact", "Fortified":
            if tags.contains("armor") { return (2, "Bonus armor scaling") }
        case "MysticGuard":
            if tags.contains("resist") { return (2, "Bonus magic resistance scaling") }
        case "ARAM_Vulnerability":
            if itemDamage { return (2, "Item damage can crit") }
            if tags.contains("burn") || picks.contains("ARAM_Firebrand") { return (2, "Burn damage can crit") }
        case "ARAM_InfernalConduit":
            if tags.contains("burn") || picks.contains("ARAM_Firebrand") { return (2, "Burn triggers") }
        case "ARAM_ProteinShake", "SteadfastPresence", "PinCushion":
            if tags.contains("armor") || tags.contains("resist") { return (2, "Bonus resistance scaling") }
        case "ARAM_DoubleTap", "ARAM_EtherealWeapon", "ARAM_Typhoon", "ARAM_DualWield", "ARAM_BladeWaltz":
            if tags.contains("hit") { return (2, "Additional on-hit applications") }
        case "ARAM_LightemUp", "KeepGoing", "ARAM_MysticPunch", "ARAM_Firebrand", "ThirdTimesTheHarm", "ARAM_TapDancer":
            if id == "ARAM_MysticPunch", tags.contains("spellHit") { return (2, "Spells apply on-hit effects") }
            if tags.contains("speed") && !picks.contains("ARAM_Purist_Caster") { return (2, "More attack triggers") }
        case "ARAM_WithHaste", "OneHitWonder":
            if tags.contains("haste") { return (2, "Ability haste scaling") }
        case "JeweledBracelet", "ARAM_CriticalHealing", "ARAM_SoulSiphon", "CriticalRhythm", "ARAM_JeweledGauntlet", "Twinfire":
            if id == "ARAM_JeweledGauntlet", tags.contains("ap"), !picks.contains("ARAM_escAPADe") {
                return (1, "Ability power adds critical chance")
            }
            if crit >= 25 { return (2, "Existing critical chance") }
        case "ARAM_ItsCritical":
            guard standardCrit else { break }
            if crit >= 100 { return (-4, "Critical chance already capped") }
            if crit > 50 { return (-1, "Partial critical chance overflow") }
        default: break
        }
        if picks.contains("ARAM_BladeWaltz"), ["ARAM_HeavyHitter", "ARAM_Marksmage", "ARAM_Firebrand", "ARAM_MysticPunch"].contains(id) {
            return (2, "Blade Waltz applies on-hit effects")
        }
        return (0, nil)
    }
}
