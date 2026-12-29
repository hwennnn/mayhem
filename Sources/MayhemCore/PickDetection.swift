import Foundation

/// Only a tagged local player's two distinct spells can establish a transition.
/// An unsupported client or locale supplies no positive evidence.
struct SpellEvidence: Equatable, Sendable {
    let player: Int
    let keys: [String]
    let blade: Int?

    init?(player: String, spells: [String: Any]) {
        var keys = [String]()
        var names = Set<String>()
        var blade: Int?
        for slot in ["summonerSpellOne", "summonerSpellTwo"] {
            guard let spell = spells[slot] as? [String: Any],
                  let name = spell["displayName"] as? String, !name.isEmpty, names.insert(name).inserted,
                  let key = spell["rawDisplayName"] as? String, key.hasPrefix("GeneratedTip_SummonerSpell_"),
                  key.hasSuffix("_DisplayName"), !keys.contains(key) else { return nil }
            let isBlade = key == "GeneratedTip_SummonerSpell_BladeWaltz_DisplayName"
                || key == "GeneratedTip_SummonerSpell_ARAM_BladeWaltz_DisplayName"
            guard (name == "Blade Waltz") == isBlade else { return nil }
            if isBlade {
                guard blade == nil else { return nil }
                blade = keys.count
            }
            keys.append(key)
        }
        self.player = player.hashValue
        self.keys = keys
        self.blade = blade
    }
}

/// One narrow, conditional detector. Never learn a pick from the picker alone.
public struct PickDetection {
    public static let id = "ARAM_BladeWaltz"
    private var baseline: SpellEvidence?
    private var pending: SpellEvidence?
    private var time: Double = 0
    private var disabled = false

    public init() {}

    public mutating func override() { disabled = true }

    public mutating func observe(_ output: SessionTracker.Output) -> Bool {
        guard !disabled else { return false }
        guard let snapshot = output.snapshot, snapshot.gameTime > 0,
              GameModeKind(gameMode: snapshot.gameMode).offersAugments,
              let current = snapshot.spellEvidence else {
            baseline = nil
            pending = nil
            return false
        }
        if let offer = output.offer {
            pending = nil
            baseline = offer.unreadSlots == 0 && offer.augmentIDs.filter({ $0 == Self.id }).count == 1
                && current.blade == nil ? current : nil
            time = snapshot.gameTime
            return false
        }
        guard let before = baseline, snapshot.gameTime != time else { return false }
        let elapsed = snapshot.gameTime - time
        guard elapsed > 0, elapsed <= 4, current.player == before.player,
              let slot = current.blade, current.keys[1 - slot] == before.keys[1 - slot] else {
            baseline = nil
            pending = nil
            return false
        }
        time = snapshot.gameTime
        guard current == pending else { pending = current; return false }
        disabled = true
        return true
    }
}
