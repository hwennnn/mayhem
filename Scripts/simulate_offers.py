#!/usr/bin/env python3
"""Generate realistic augment offers for review, and render what mayhem-sim says about them.

    python3 Scripts/simulate_offers.py --seed 1 --count 60 > offers.json
    swift run mayhem-sim --explain < offers.json > notes.json
    python3 Scripts/simulate_offers.py --render offers.json < notes.json

Standard library only. The same seed always gives the same offers.
"""
import argparse
import json
import random
import sys
from pathlib import Path

RESOURCES = Path(__file__).resolve().parent.parent / "Sources" / "MayhemCore" / "Resources"
DAMAGE_WORDS = ("attack damage", "ability power", "critical", "lethality", "penetration")
LOOKALIKES = [
    ["Scoped Weapons", "Scopier Weapons", "Scopiest Weapons"],
    ["Stats!", "Stats on Stats!", "Stats on Stats on Stats!"],
    ["Transmute: Gold", "Transmute: Prismatic", "Transmute: Chaos"],
    ["Recursion", "Infinite Recursion", "Ultimate Recursion"],
    ["Jeweled Gauntlet", "jeweled gauntIet", "Its Critical"],
    ["Mountain Soul", "Ocean Soul", "Infernal Soul"],
    ["Upgrade Infinity Edge", "Upgrade Ravenous Hydra", "Upgrade Sundered Sky"],
]


def load(name):
    return json.loads((RESOURCES / name).read_text())


class Data:
    def __init__(self):
        base = load("base.json")
        self.content = load("augments.json")
        self.champions = load("champions.json")
        self.pairs = load("pairs.json")
        self.levels = load("tips.json")["pickLevels"]
        self.names = {c["id"]: c["name"] for c in base["champions"]}
        self.items = [i["name"] for i in base["items"]]
        self.augments = [a for a in base["augments"] if not a.get("variantOnly")]
        self.by_name = {a["name"]: a["id"] for a in self.augments}
        self.paired = {p["champion"] for p in self.pairs}

    def effect(self, augment):
        return (self.content.get(augment["id"], {}).get("effect") or "").lower()

    def rules(self, augment):
        return self.content.get(augment["id"], {}).get("rules") or []

    def with_trait(self, trait):
        return sorted(k for k, v in self.champions.items() if trait in v["traits"])


def owned_items(data, rng, champion, outside=False):
    count = rng.choice([0, 0, 1, 2, 2, 3, 4, 5])
    builds = data.champions.get(champion, {}).get("builds") or []
    pool = [item for build in builds for item in build["items"]]
    if outside or not pool:
        return rng.sample(data.items, count or 2)
    if rng.random() < 0.6:
        pool = list(rng.choice(builds)["items"]) + rng.sample(pool, min(2, len(pool)))
    picked = []
    for item in rng.sample(pool, len(pool)):
        if item not in picked and len(picked) < count:
            picked.append(item)
    if picked and rng.random() < 0.25:
        picked.append(rng.choice(data.items))
    return picked


def offer(data, rng, case, champion, augments, outside=False, display=None):
    return {
        "case": case,
        "champion": display or data.names.get(champion, champion),
        "championID": champion,
        "level": rng.choice(data.levels),
        "items": owned_items(data, rng, champion, outside),
        "augments": augments,
    }


def generate(seed, count):
    rng = random.Random(seed)
    data = Data()
    ids = sorted(data.champions)
    names = [a["name"] for a in data.augments if a["name"]]
    damage = [a["name"] for a in data.augments if any(w in data.effect(a) for w in DAMAGE_WORDS)]
    attack_speed = [a["name"] for a in data.augments if "attack speed" in data.effect(a)]
    no_rules = [a["name"] for a in data.augments if a["name"] and not data.rules(a)]
    unpaired = [c for c in ids if c not in data.paired]
    mages = [c for c in data.with_trait("abilityPower") if "autoAttacker" not in data.champions[c]["traits"]]
    paired_augments = {}
    for pair in data.pairs:
        paired_augments.setdefault(pair["champion"], []).append(pair["augment"])
    id_to_name = {a["id"]: a["name"] for a in data.augments}

    awkward = [
        lambda: offer(data, rng, "tank offered damage", rng.choice(data.with_trait("tank")), rng.sample(damage, 3)),
        lambda: offer(data, rng, "mage offered attack speed", rng.choice(mages), rng.sample(attack_speed, 3)),
        lambda: offer(data, rng, "champion without pairs", rng.choice(unpaired), rng.sample(names, 3)),
        lambda: offer(data, rng, "augments without rules", rng.choice(ids), rng.sample(no_rules, 3)),
        lambda: offer(data, rng, "unknown champion", "Nobody", rng.sample(names, 3), display="Nobody the Unseen"),
        lambda: offer(data, rng, "lookalike names", rng.choice(ids), list(rng.choice(LOOKALIKES))),
        lambda: offer(data, rng, "items outside builds", rng.choice(ids), rng.sample(names, 3), outside=True),
    ]

    offers = []
    for index in range(count):
        if index % 4 == 3:
            offers.append(awkward[(index // 4) % len(awkward)]())
            continue
        champion = rng.choice(ids)
        picked = rng.sample(names, 3)
        known = [id_to_name[a] for a in paired_augments.get(champion, []) if a in id_to_name]
        if known and rng.random() < 0.5:
            name = rng.choice(known)
            if name not in picked:
                picked[rng.randrange(3)] = name
        offers.append(offer(data, rng, "normal", champion, picked))
    return offers


def render(offers, notes):
    data = Data()
    lines = []
    for index, (asked, told) in enumerate(zip(offers, notes), start=1):
        profile = data.champions.get(asked["championID"])
        lines.append(f"#{index} [{asked['case']}] {asked['champion']} level {asked['level']}")
        if profile:
            lines.append(f"   {profile['damage']} {profile['range']} | {', '.join(profile['traits'])} | {profile.get('role', '')}")
            lines.append(f"   {profile['summary']}")
        lines.append(f"   owns: {', '.join(asked['items']) or '-'}")
        if told.get("unmatched"):
            lines.append(f"   UNMATCHED: {told['unmatched']}")
        for card in told["cards"]:
            lines.append(f"   * {card['title']}: {card.get('effect') or '(no effect)'}")
            if card.get("fit"):
                lines.append(f"       [{card.get('kind')}/{card['source']}] {card['fit']}")
            for losing in card.get("losingCandidates") or []:
                lines.append(f"       (lost: {losing.get('kind')} traits={losing['matchedTraits']} weight={losing['weight']}) {losing['note']}")
        for build in told["builds"]:
            lines.append(f"   > {build['name']} ({build.get('reason')}): {', '.join(build['items'])}")
        lines.append("")
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--count", type=int, default=60)
    parser.add_argument("--render", metavar="OFFERS", help="offers file; mayhem-sim output is read from stdin")
    args = parser.parse_args()
    if args.render:
        print(render(json.loads(Path(args.render).read_text()), json.load(sys.stdin)))
    else:
        json.dump(generate(args.seed, args.count), sys.stdout, indent=1, ensure_ascii=False)
        print()


if __name__ == "__main__":
    main()
