#!/usr/bin/env python3
"""Regenerates Sources/MayhemCore/Resources/base.json from public static data.

Downloads are cached in research/cache/. Pass --refresh to fetch again.
"""
import datetime
import json
import pathlib
import ssl
import sys
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
CACHE = ROOT / "research" / "cache"
OUT = ROOT / "Sources" / "MayhemCore" / "Resources" / "base.json"

DDRAGON = "https://ddragon.leagueoflegends.com"
CDRAGON = "https://raw.communitydragon.org/latest"
GAME_DATA = CDRAGON + "/plugins/rcp-be-lol-game-data/global/default/v1"

VERSIONS_URL = DDRAGON + "/api/versions.json"
METADATA_URL = CDRAGON + "/content-metadata.json"
AUGMENT_LISTS_URL = GAME_DATA + "/augment-lists.json"
AUGMENTS_URL = GAME_DATA + "/cherry-augments.json"

SYSTEM_CA_BUNDLE = "/etc/ssl/cert.pem"
ARAM_MAP = "12"
RARITIES = {
    "kSilver": "silver",
    "kGold": "gold",
    "kPrismatic": "prismatic",
    "kEventChoice": "event",
}


def tls_context():
    context = ssl.create_default_context()
    if not context.cert_store_stats()["x509_ca"] and pathlib.Path(SYSTEM_CA_BUNDLE).exists():
        context.load_verify_locations(SYSTEM_CA_BUNDLE)
    return context


def fetch(url, name, refresh):
    path = CACHE / name
    if refresh or not path.exists():
        request = urllib.request.Request(url, headers={"User-Agent": "mayhem-build-data"})
        with urllib.request.urlopen(request, timeout=60, context=tls_context()) as response:
            path.write_bytes(response.read())
    return json.loads(path.read_text(encoding="utf-8"))


def list_ids(lists, mode):
    entries = next(entry["augmentList"] for entry in lists if entry["modeName"] == mode)
    return [path.rsplit("/", 1)[-1] for path in entries]


def main():
    refresh = "--refresh" in sys.argv
    CACHE.mkdir(parents=True, exist_ok=True)

    patch = ".".join(fetch(METADATA_URL, "content-metadata.json", refresh)["version"].split(".")[:2])
    versions = fetch(VERSIONS_URL, "versions.json", refresh)
    version = next(v for v in versions if v.startswith(patch + "."))
    data_url = f"{DDRAGON}/cdn/{version}/data/en_US"
    champion_url = data_url + "/champion.json"
    item_url = data_url + "/item.json"

    lists = fetch(AUGMENT_LISTS_URL, "augment-lists.json", refresh)
    details = {a["augmentNameId"]: a for a in fetch(AUGMENTS_URL, "cherry-augments.json", refresh)}
    main_ids = list_ids(lists, "KIWI")
    variant_ids = [i for i in list_ids(lists, "KIWI_JADE") if i not in set(main_ids)]

    augments = []
    missing = []
    for augment_id, variant_only in [(i, False) for i in main_ids] + [(i, True) for i in variant_ids]:
        detail = details.get(augment_id)
        if detail is None:
            missing.append(augment_id)
            continue
        entry = {
            "id": augment_id,
            "name": detail["nameTRA"].strip(),
            "rarity": RARITIES[detail["rarity"]],
            "tags": detail.get("augmentDisplayTags") or [],
        }
        if variant_only:
            entry["variantOnly"] = True
        augments.append(entry)

    champions = [
        {
            "id": c["id"],
            "key": int(c["key"]),
            "name": c["name"],
            "tags": c["tags"],
            "resource": c["partype"],
            "attackRange": c["stats"]["attackrange"],
        }
        for c in fetch(champion_url, f"champion-{version}.json", refresh)["data"].values()
    ]
    champions.sort(key=lambda c: c["name"])

    on_map = {
        int(item_id): item
        for item_id, item in fetch(item_url, f"item-{version}.json", refresh)["data"].items()
        if item["maps"].get(ARAM_MAP)
    }
    buyable = {item_id for item_id, item in on_map.items() if item["gold"]["purchasable"]}
    transformed = {item_id for item_id, item in on_map.items() if item.get("specialRecipe") in buyable}
    lowest_id = {}
    for item_id in sorted(buyable | transformed):
        lowest_id.setdefault(on_map[item_id]["name"], item_id)
    items = [{"id": item_id, "name": name} for name, item_id in sorted(lowest_id.items())]

    base = {
        "patch": patch,
        "dataDragonVersion": version,
        "fetched": datetime.date.today().isoformat(),
        "sources": [VERSIONS_URL, METADATA_URL, AUGMENT_LISTS_URL, AUGMENTS_URL, champion_url, item_url],
        "augments": augments,
        "champions": champions,
        "items": items,
    }
    OUT.write_text(json.dumps(base, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")

    print(f"patch {patch}, Data Dragon {version}")
    print(f"augments: {len(main_ids)} in the Mayhem list, {len(variant_ids)} variant-only, {len(augments)} written")
    if missing:
        print(f"no details for {len(missing)} ids: {', '.join(missing)}")
    print(f"champions: {len(champions)}, items: {len(items)} ({len(transformed)} reached only by transforming another item)")


if __name__ == "__main__":
    main()
