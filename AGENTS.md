# Working on Mayhem

Mayhem is a macOS overlay that explains ARAM Mayhem augment cards. Read `README.md` for what it does. This file is for people and agents changing it.

## Rules that never bend

1. No win rates or pick rates for augments or items, anywhere: app, bundled data, tests, docs.
2. Each card gets a letter (S to D) for the champion being played, and the highest placed card is marked. That is all the ranking there is: the letter comes from data, never from hand-written notes, and no number behind it is stored or shown. Notes still only describe; they never say "best", "pick this", "keep" or "reroll this". (Changed by the owner on 2026-12-28 after the first real game: notes alone did not help choose.)
3. Read the screen and the Live Client Data API on `127.0.0.1:2999` only. No memory reading, injection, simulated input, game-file changes or League Client (LCU) API.
4. Captured frames stay in memory. Never write them to disk, logs or the network.
5. Diagnostics hold numbers and fixed labels only: no text read from the screen, no names, no paths. The one exception the owner has allowed is the field trace (`FieldTrace`, `MAYHEM_TRACE=1`): a separate local file, off by default, never part of Copy Diagnostics, that holds text read from the card area and never a picture.

`DisplayGuard` and `Scripts/check_content.py` enforce 1 and 2 for text. If a change needs one of these rules relaxed, stop and ask the owner.

## Commands

| Task | Command | Exit code |
| --- | --- | --- |
| Build the app | `make app` | 0 when `build/Mayhem.app` exists |
| Content and docs checks (seconds, no build) | `make check` | 0 when clean |
| Everything CI runs | `make ci` | 0 when clean |
| All tests, including the slow reader matrix | `make test` | 0 when all pass |
| Readiness checks | `build/Mayhem.app/Contents/MacOS/Mayhem --self-test --json` | 0 when no row failed |
| Scripted match without League | `make rehearse` (report in `build/rehearsal.json`) | 0 when every check passed |
| What the card reader sees in a picture | `build/Mayhem.app/Contents/MacOS/Mayhem --read-image <picture.png>` | 0 when the picture opened |
| Notes for an offer, as JSON | `swift run mayhem-sim --explain < offer.json` | 0 on success |
| Simulated offers for review | `python3 Scripts/simulate_offers.py --seed 1 --count 60` | 0 |

`mayhem-sim` reads a JSON array of offers on stdin: `[{"champion":"Ahri","level":7,"items":[],"augments":["Eureka","Mystic Punch","Jeweled Gauntlet"]}]`. Anything else exits 1.

On a shared machine, prefix heavy commands with a queue wrapper: `make WRAP=<wrapper> ci`.

## Layout

| Path | What lives there |
| --- | --- |
| `Sources/MayhemCore` | Everything testable without a window: content, name matching, note engine, Live Client reader, card reader, session tracker, diagnostics |
| `Sources/MayhemCore/Resources` | Bundled content (`augments.json`, `champions.json`, `pairs.json`, `tips.json`, `base.json`) |
| `Sources/MayhemCore/ThirdParty` | Code adapted from other projects, each with its notice |
| `Sources/Mayhem` | The AppKit app: one `AppModel` owns the state; views only draw it |
| `Sources/mayhem-sim` | Command-line simulator over the same core |
| `Tests` | `MayhemCoreTests` (core) and `MayhemTests` (app logic and layout) |
| `Scripts` | Build, data and check scripts. Python uses the standard library only |
| `docs` | `CONTENT.md` (how to write notes), `WEXI.md` (what was adapted and why) |

## Changing things

- **Notes or builds:** edit the JSON in `Resources`, follow `docs/CONTENT.md`, run `make check`, then look at a few offers with `mayhem-sim --explain`.
- **Card reading or game state:** change `MayhemCore`, add a test next to the change, run `make ci`, then `make rehearse`.
- **Overlay or windows:** change `Sources/Mayhem`, run `make ci` and `make rehearse`, and look at `make screenshots` output before and after.
- **New patch:** `python3 Scripts/build_data.py` refreshes `base.json` from Data Dragon and Community Dragon. Review the diff; new augments need notes. The data files number patches 16.x; the app shows the player's number (26.x) through `PatchName.display`.

Keep Swift expressions short. The CI compiler is older than a current local one and gives up on long chains ("unable to type-check this expression in reasonable time"): give array literals an explicit type and build long strings in steps.

## Pull requests

- One behaviour per pull request, opened as a draft. Run `make ci` before every push.
- CI on a draft runs the content and docs checks only. The macOS build and tests run when the pull request is marked ready, or when it carries the `run-mac` label.
- Say what was checked and how, and list what was not checked. A real game is the only proof for anything about League itself; the rehearsal is not.
- No images in commits except the mock pictures under `docs/assets/`. No game artwork, fonts, scraped pages or third-party tables in git.

## Ask a person first

- Anything touching the five rules above.
- A new network request, a new data source, or a new permission.
- Adding a licence, a release, signing or distribution.
- Changing how tiers are sourced or labelled.
