#!/usr/bin/env python3
"""Check the bundled content files. Runs anywhere Python 3 runs; no Swift needed.

Exit 0 when clean, 1 when anything is wrong. Pass --json for a machine-readable result.
"""
import json
import re
import sys
from pathlib import Path

RESOURCES = Path(__file__).resolve().parent.parent / "Sources" / "MayhemCore" / "Resources"

TRAITS = {
    "melee", "ranged", "physical", "magic", "mixedDamage", "autoAttacker", "onHit", "crit",
    "abilityPower", "attackDamage", "healthScaling", "tank", "healer", "shielder", "dashes",
    "immobile", "poke", "burst", "sustainedDamage", "crowdControl", "stealth", "summons",
    "manaless", "energy", "stacking", "ultReliant", "lowCooldowns", "areaDamage",
    "damageOverTime", "executes", "longRange", "shortRange",
}
KINDS = {"synergy", "tradeoff", "conflict"}
LIMITS = {"effect": 90, "note": 110, "when": 60, "summary": 80}

# Wording the overlay must never show: rates, tiers, rankings and pick advice.
BANNED = [
    r"win ?rate", r"pick ?rate", r"ban ?rate", r"\d+(\.\d+)?\s*%\s*(win|pick)", r"\bwr\b",
    r"\b[sabcd][-+ ]?tier\b", r"\btier\b", r"\btop tier\b", r"\bmeta\b", r"\bop\b",
    r"\bbest\b", r"\bbetter than\b", r"\bworse than\b", r"\bstrongest\b", r"\bweakest\b",
    r"#1\b", r"\bpick this\b", r"\bmust pick\b", r"\btake this\b", r"\balways take\b",
    r"\bnever take\b", r"\bskip this\b", r"\bkeep this\b", r"\brecommended\b",
]
CARD_ONLY = [r"\breroll", r"\brefresh"]


def load(name):
    return json.loads((RESOURCES / name).read_text(encoding="utf-8"))


def banned_in(text, tip=False):
    patterns = BANNED if tip else BANNED + CARD_ONLY
    return [p for p in patterns if re.search(p, text, re.IGNORECASE)]


def main():
    problems = []

    def bad(where, what):
        problems.append(f"{where}: {what}")

    def text(where, value, limit=None, tip=False):
        if not isinstance(value, str) or not value.strip():
            bad(where, "empty text")
            return
        if limit and len(value) > limit:
            bad(where, f"{len(value)} characters, limit {limit}")
        for pattern in banned_in(value, tip):
            bad(where, f"banned wording /{pattern}/ in {value!r}")

    base = load("base.json")
    augment_ids = {a["id"] for a in base["augments"]}
    champion_ids = {c["id"] for c in base["champions"]}
    items = {(i["name"] if isinstance(i, dict) else i) for i in base["items"]}

    augments = load("augments.json")
    for aid, entry in augments.items():
        if aid not in augment_ids:
            bad(f"augments.{aid}", "unknown augment id")
        if "effect" in entry:
            text(f"augments.{aid}.effect", entry["effect"], LIMITS["effect"])
        for n, rule in enumerate(entry.get("rules", [])):
            where = f"augments.{aid}.rules[{n}]"
            for trait in rule.get("when", []) + rule.get("unless", []):
                if trait not in TRAITS:
                    bad(where, f"unknown trait {trait!r}")
            if "kind" in rule and rule["kind"] not in KINDS:
                bad(where, f"unknown kind {rule['kind']!r}")
            if "weight" in rule and rule["weight"] not in (1, 2, 3):
                bad(where, "weight must be 1, 2 or 3")
            text(where, rule.get("note"), LIMITS["note"])

    champions = load("champions.json")
    for cid, entry in champions.items():
        where = f"champions.{cid}"
        if cid not in champion_ids:
            bad(where, "unknown champion id")
        for trait in entry.get("traits", []):
            if trait not in TRAITS:
                bad(where, f"unknown trait {trait!r}")
        if "summary" in entry:
            text(f"{where}.summary", entry["summary"], LIMITS["summary"])
        builds = entry.get("builds", [])
        if len(builds) == 1:
            bad(where, "a single build path reads as the only choice; give two or more")
        for n, build in enumerate(builds):
            text(f"{where}.builds[{n}].name", build.get("name"))
            text(f"{where}.builds[{n}].when", build.get("when"), LIMITS["when"])
            for item in build.get("items", []):
                if item not in items:
                    bad(f"{where}.builds[{n}]", f"unknown item {item!r}")

    seen = set()
    for n, pair in enumerate(load("pairs.json")):
        where = f"pairs[{n}]"
        key = (pair.get("champion"), pair.get("augment"))
        if key in seen:
            bad(where, f"duplicate pair {key}")
        seen.add(key)
        if key[0] not in champion_ids:
            bad(where, f"unknown champion {key[0]!r}")
        if key[1] not in augment_ids:
            bad(where, f"unknown augment {key[1]!r}")
        if "kind" in pair and pair["kind"] not in KINDS:
            bad(where, f"unknown kind {pair['kind']!r}")
        text(where, pair.get("note"), LIMITS["note"])

    tips = load("tips.json")
    for n, tip in enumerate(tips.get("reroll", [])):
        text(f"tips.reroll[{n}]", tip, LIMITS["note"], tip=True)

    summary = {
        "ok": not problems,
        "patch": base.get("patch"),
        "augments": len(augments),
        "champions": len(champions),
        "pairs": len(seen),
        "problems": problems,
    }
    if "--json" in sys.argv:
        print(json.dumps(summary, indent=2))
    else:
        for line in problems:
            print(line)
        print(f"content: {summary['augments']} augments, {summary['champions']} champions, "
              f"{summary['pairs']} pairs, patch {summary['patch']}: "
              f"{'ok' if summary['ok'] else str(len(problems)) + ' problems'}")
    return 0 if summary["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
