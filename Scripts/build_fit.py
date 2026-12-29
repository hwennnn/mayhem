"""Build the offline Fit index. Only the pinned Data Dragon item file is fetched."""
import argparse
import json
from pathlib import Path
from urllib.request import urlopen

ROOT = Path(__file__).resolve().parents[1] / "Sources/MayhemCore/Resources"
# Explicit mechanics, independent of note text, candidate order and editorial weights.
KIT = {
    "abilityPower": "BigBrain Eureka Marksmage WitchfulThinking PhenomenalEvil WarlockJuicebox ADAPt JeweledGauntlet",
    "attackDamage": "BluntForce escAPADe",
    "autoAttacker": "Deft MysticPunch DoubleTap Firebrand HeavyHitter Typhoon DualWield ShrinkRay TapDancer ThirdTimesTheHarm ScopedWeapons ScopierWeapons ScopiestWeapons GetExcited StillHere FlowOfSpirit",
    "onHit": "EtherealWeapon Typhoon DualWield DoubleTap BladeWaltz",
    "tank": "Goliath CelestialBody TankEngine HeavyHitter Fortified SteadfastPresence SlimeTime PressureCooker ArmoredImpact PinCushion MysticGuard DawnbringersResolve",
    "healthScaling": "Goliath CelestialBody TankEngine",
    "healer": "FirstAidKit CriticalHealing CircleofDeath ProteinShake AllForYou SonicBoom SpiritBomb WindspeakersBlessing EnchantingButterflies EmpoweredByTheFaithful",
    "shielder": "FirstAidKit CriticalHealing MightyShield ProteinShake DoubleDefense SpiritBomb WindspeakersBlessing",
    "dashes": "Dashing OutlawsGrit SwiftAndSafe ShadowRunner",
    "ultReliant": "UltimateRecursion UltimateRevolution UltimateAwakening CantTouchThis ArcaneAxiom UltimateUnstoppable FinalForm ItsKillingTime",
    "crit": "SoulSiphon ItsCritical CriticalRhythm DoubleTap",
    "lowCooldowns": "MagicMissile PhenomenalEvil MasterofDuality Archmage",
    "damageOverTime": "InfernalConduit Vulnerability Erosion",
    "longRange": "SkilledSniper MagicMissile BangBang",
    "poke": "SearingDawn PhenomenalEvil",
    "stealth": "ShadowRunner",
    "summons": "Minionmancer",
    "sustainedDamage": "Erosion Hellbent TakeemDownDownDown",
    "areaDamage": "MagicMissile InfernalConduit",
    "burst": "BurstingTeeth",
    "mixedDamage": "ThreadtheNeedle",
    "immobile": "LegDay",
    "stacking": "StackosaurusRex",
}
CONFLICT = {
    "ultReliant": "BacktoBasics",
    "attackDamage": "ADAPt",
    "abilityPower": "escAPADe",
    "healthScaling": "GiftoftheDrowned GlassCannon",
}
STATS = {
    "FlatMagicDamageMod": ("ap", 35), "FlatPhysicalDamageMod": ("ad", 25),
    "FlatHPPoolMod": ("health", 150), "FlatMPPoolMod": ("mana", 200),
    "FlatArmorMod": ("armor", 25), "FlatSpellBlockMod": ("resist", 25),
    "PercentAttackSpeedMod": ("speed", .2),
}
ITEMS = {
    "burn": ["Blackfire Torch", "Liandry's Torment"],
    "hit": ["Nashor's Tooth", "Blade of The Ruined King", "Wit's End", "Guinsoo's Rageblade", "Titanic Hydra"],
    "Upgrade_IE": ["Infinity Edge"], "Upgrade_Collector": ["The Collector"],
    "Upgrade_Sheen": ["Sheen", "Lich Bane", "Trinity Force", "Iceborn Gauntlet"],
    "Upgrade_Immolate": ["Hollow Radiance", "Sunfire Aegis"],
    "Upgrade_ZH": ["Zhonya's Hourglass"], "Upgrade_Ravenous": ["Ravenous Hydra"],
    "Upgrade_SunderedSky": ["Sundered Sky"], "Upgrade_Stormsurge": ["Stormsurge"],
    "Upgrade_SwordOfBlossom": ["Sword of Blossoming Dawn"], "Upgrade_DeathDance": ["Death's Dance"],
}


def unique(rows):
    result = {row["id"]: row for row in rows}
    if not all(result) or len(rows) != len(result):
        raise ValueError("invalid or duplicate IDs")
    return result


def generate(base, profiles, dragon):
    patch = base["patch"]
    if patch != "16.24" or dragon["version"] != base["dataDragonVersion"]:
        raise ValueError("review mechanics and source versions before changing patch")
    champions = unique(base["champions"])
    augments = unique(base["augments"])
    items = unique(base["items"])
    ids = {key.removeprefix("ARAM_"): key for key in augments}
    if len(ids) != len(augments) or set(profiles) != set(champions):
        raise ValueError("ambiguous augment or incomplete champion data")
    kit = {}
    for name, profile in profiles.items():
        def matches(rules):
            return {ids[key] for trait, keys in rules.items() if trait in profile["traits"] for key in keys.split()}
        positive, negative = matches(KIT), matches(CONFLICT)
        kit[name] = {key: (1 if key in positive else -1) for key in positive ^ negative}
    signals = {}
    if not all(set(names) <= {item["name"] for item in items.values()} for names in ITEMS.values()):
        raise ValueError("unknown item dependency")
    for key, item in items.items():
        source = dragon["data"][str(key)]
        if source["name"] != item["name"]:
            raise ValueError(f"item mismatch {key}")
        stats = source["stats"]
        tags = [tag for stat, (tag, floor) in STATS.items() if stats.get(stat, 0) >= floor]
        tags += [ids[tag] if tag not in ("hit", "burn") else tag for tag, names in ITEMS.items() if item["name"] in names]
        crit = stats.get("FlatCritChanceMod", 0)
        if not 0 <= crit <= 1:
            raise ValueError("invalid critical chance")
        signals[key] = dict(tags=sorted(tags), crit=round(100 * crit))
    return dict(patch=patch, version=dragon["version"], kit=kit, items=signals,
                noMana=sorted(k for k, v in champions.items() if v["resource"] not in ("", "Mana")),
                mana=sorted(k for k, v in champions.items() if v["resource"] == "Mana"),
                candidates=sorted(augments))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--items", type=Path, help="local copy of the pinned item.json")
    args = parser.parse_args()
    base = json.loads((ROOT / "base.json").read_text())
    version = base["dataDragonVersion"]
    if args.items:
        payload = args.items.read_bytes()
    else:
        url = f"https://ddragon.leagueoflegends.com/cdn/{version}/data/en_US/item.json"
        with urlopen(url, timeout=15) as response:
            payload = response.read(8_000_000)
    result = generate(base, json.loads((ROOT / "champions.json").read_text()), json.loads(payload))
    out = ROOT / "fit.json"
    tmp = out.with_suffix(".tmp")
    tmp.write_text(json.dumps(result, sort_keys=True, separators=(",", ":")) + "\n")
    tmp.replace(out)
