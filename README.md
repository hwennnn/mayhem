# Mayhem

Mayhem is a macOS companion for League of Legends ARAM Mayhem. A badge above each card shows **Fit from 0 to 10** for your champion, inventory and recorded picks. Higher means stronger supporting evidence. Fit is a relative guide with no probability interpretation. Cards stay in screen order and ties stay tied.

Optional once per launch, turn on **M → Infer card clicks (experimental)**. During a verified, frontmost Mayhem picker, the app briefly checks for a left click inside a stable card and verifies the transition back to play. Inferred picks affect Fit immediately. **M → Inferred picks** lets you remove a wrong guess or confirm it. Disabling the option clears guesses. Fast clicks and ambiguous screens can be missed. No mouse events are sent, and nothing is saved.

Use **M → Confirmed picks** to record a missed pick. Uncheck to correct a pick. Mayhem can recognize Blade Waltz only if the local spell slot changes to its exact name and key twice after the offer. This signal is unverified in a live game. The menu shows the latest offer plus your confirmed picks. Use **All augments** for a missed offer or after a long disconnect. Mayhem never makes a choice in League. The overlay stays click-through.

![The demo picker with three Fit badges and the current build on the left](https://github.com/user-attachments/assets/67f45109-bbfd-4446-8d26-b36c1e7bdf49)

![The same over four cards, as most real offers have](https://github.com/user-attachments/assets/21f0299d-8a75-4134-b570-fe2ef4d43453)

*Demo mode. The picker is a drawn mock, not the game.*

> **Status: tried in a handful of real games on one Mac.** The pictures here are drawn mocks without game artwork. See [What is real, and what is not](#what-is-real-and-what-is-not).

## Quickstart

Needs a Mac on macOS 14 or later and Apple's command line tools (`xcode-select --install`; full Xcode works too). Nothing else is installed or downloaded to build: no Homebrew, no packages, no account.

```sh
git clone https://github.com/hwennnn/mayhem.git
cd mayhem
make app         # builds build/Mayhem.app, about a minute the first time
make self-test   # every row should say ok, waiting or not run
make run         # opens it
```

1. Mayhem has no Dock icon. Look for the **M** in the menu bar. Running `make run` again brings its window back.
2. Choose **Demo mode** from the menu. A mock picker opens with a badge above each card. This needs no permission and no network.
3. In the Mayhem window, open **Setup** and grant Screen Recording. Then quit and reopen Mayhem: macOS applies the permission only when an app starts.
4. In League, set the game to **Borderless** or **Windowed**. An overlay cannot draw over exclusive full screen.
5. Start an ARAM Mayhem game. Badges appear when the augment picker opens and go away when it closes.

Good to know on a new Mac:

| Thing | What to expect |
| --- | --- |
| Rebuilding | The app is signed on your Mac without a developer identity, so macOS treats each build as a new app. Build once, then grant Screen Recording. After a later rebuild, remove Mayhem from the Screen Recording list and add it again |
| No network | Fit, builds and the demo work. Icons show as letter placeholders and tiers say Unranked until the Mac is online once |
| Game language | English only. The card titles are read from the screen and matched to English names |
| Screen shape | Checked on drawn pickers from 1024x768 to 2560x1440, including 21:9. On 32:9 the outer cards may not be read |
| Running the tests | `make test` and `make ci` need full Xcode. `make app`, `make self-test` and `make rehearse` do not |

![The Mayhem window: one status line, one button, and general reroll facts](docs/assets/main-window.png)

## What you see

| Where | What |
| --- | --- |
| A badge above each card | One whole-number Fit. A question mark means limited evidence, including an unsupported midpoint of 5. A dash means unread or unavailable |
| Build panel, all game | Your champion and up to three item sets with icons. The set you have bought most into comes first and lists what you still lack. It starts on the left edge; drag it by its header to put it anywhere in the game window, and double-click the header to send it back. Only the header takes clicks; the rest lets them through to the game |
| Champion select | Portrait, name and tier for your team and the bench, strongest first |
| Mayhem window | Whether it is ready, a champion browser, and setup checks |

Badges stay in screen order, one per card. Use `mayhem-sim --explain` to inspect the evidence behind a score.

![Champion select: the list of champions with their tiers beside the client](https://github.com/user-attachments/assets/23e6d358-9414-4291-98ac-06e9a4f22b1f)

*A drawn mock. The tiers in this picture are made up; in the app they come from AramMeta.*

## What it does and does not do

- It reads the League window and the game’s Live Client Data API on `127.0.0.1:2999`. Optional click inference checks button state and position only during a recognized foreground picker.
- It does not read game memory, inject code, send input, change game files, or use the League Client (LCU) API.
- It shows no win rates or pick rates for augments or items. Riot's developer policy forbids those, and the app refuses to display text that looks like them. Optional aggregate evidence is reduced to coarse buckets. No rate is stored or shown.
- It shows nothing the game hides from you, such as enemy cooldowns.
- The overlay lets every click through to the game and never takes focus.

## Privacy and permissions

| Thing | What happens |
| --- | --- |
| Screen Recording | Used to take a picture of the game window and read the card titles on device. Pictures stay in memory and are dropped after reading. They are never saved or sent |
| Network | Three hosts only: the game on `127.0.0.1`, `ddragon.leagueoflegends.com` for champion and item icons, and `arammeta.com` for cached tier and build evidence with a small patch request budget. No player data is sent to any of them |
| Analytics, accounts | None |
| Files written | A diagnostics log in `~/Library/Logs/Mayhem` and a cache in `~/Library/Caches/app.mayhem.overlay`. Both are safe to delete |

**Copy Diagnostics** (menu and window) copies a short report: states, sizes and timings. For a changed offer, the suggestion line gives the time from capture start to panel update and counts cards with champion, overall or missing provider evidence, independently of offline Fit. This time excludes the wait for the next capture and any earlier missed reads. Diagnostics hold no pictures, no text read from the screen, no player or champion names and no file paths.

### Field trace, for a first game on a new Mac

The diagnostics can say that a card was not read, but not what the reader saw instead. For that there is an opt-in trace, off unless you start Mayhem with it:

```sh
open --env MAYHEM_TRACE=1 --env MAYHEM_FULL_LOG=1 build/Mayhem.app
```

| Switch | What it does |
| --- | --- |
| `MAYHEM_TRACE=1` | Writes `~/Library/Logs/Mayhem/trace.jsonl`: the text lines read in the card area of the game window with their positions, what each card column gave, and the game mode, your champion, level and items. Text in that area can include name tags over champions. No pictures. It stays on your Mac and is not part of Copy Diagnostics |
| `MAYHEM_FULL_LOG=1` | Lifts the diagnostics log's rate limit and its 256 KB cap, so one whole game is kept. Still numbers and fixed labels only |

To check a picker the reader missed, save a screenshot of it yourself (Shift-Command-3) and run `build/Mayhem.app/Contents/MacOS/Mayhem --read-image <picture.png>`. It prints what the reader finds and writes nothing.

## Where the content comes from

| Content | Source | Refreshed |
| --- | --- | --- |
| Augment names and game text, champions, items | Riot's Data Dragon and Community Dragon, patch 26.24 (the data files call it 16.24) | `python3 Scripts/build_data.py` on a new patch |
| Effect lines, fit notes, build paths, reroll facts | Written by hand for this project: 243 augments, 173 champions | Edited in `Sources/MayhemCore/Resources`; see [docs/CONTENT.md](docs/CONTENT.md) |
| Champion and item icons | Data Dragon, downloaded when first shown and cached on disk. Not in this repository | Automatically, by patch |
| Champion tier labels | [AramMeta](https://arammeta.com/en/?ref=mayhem), under its [data-use terms](https://github.com/Lanternko/arammeta#data-use-terms) | One request per patch, cached |
| Fit | Data Dragon item stats and champion resources, bundled kit traits, reviewed mechanics and optional [Data: AramMeta](https://arammeta.com/en/?ref=mayhem) | `python3 Scripts/build_fit.py` for the local index. Up to four aggregate requests per patch at match start |
| Card-slot reading rules | Adapted from [Wexi-LoL](https://github.com/Loeraw/Wexi-LoL) (MIT); see [docs/WEXI.md](docs/WEXI.md) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) | Pinned revision |

Tier labels come from a sample of games and can be wrong for rarely played champions. If the data is missing, invalid or for another patch, Mayhem shows **Unranked** instead of guessing.

In champion select the list is ordered strongest first, and it includes the bench: the client shows benched champions as pictures only, so Mayhem matches each picture against the champion icons it already shows. In a game, the build column shows the item sets players build on your champion, the one you have bought most into first, each listing what you still lack; until that data is fetched it shows the written build notes.

Fit updates when the Live Client reports a purchase or sale and when recorded picks change. The underlying kit note is separate. Unknown player identity leaves Fit unavailable. Evidence downloaded during an offer takes effect on the next picker. See [Fit mechanics, coverage and refresh](docs/FIT.md).

## What is real, and what is not

| Checked how | What |
| --- | --- |
| **Real, on this Mac** | The app builds from a clean checkout. Screen capture of a single window through ScreenCaptureKit. On-device text reading. The overlay window: position, click-through, no focus taken. CPU and memory while idle |
| **Real games, one Mac, one patch** | Earlier builds read three- and four-card offers and followed rerolls. Those timings excluded the wait for a scan. The Live Client answers in this mode (it names the mode `KIWI`). Champion select is found with its two-line heading |
| **Built from real traces, not yet seen working live** | Dragging the build panel while the game has the pointer. Naming the bench from its pictures (checked against one real lobby screenshot) |
| **Mocked** | The pictures in this file. The rehearsal's picker, Live Client server and champion select |
| **Unknown** | Live Fit and click inference, other screen sizes and aspect ratios in a real game, other client languages, and whether the measured positions hold after a patch changes the picker |

`make rehearse` plays a whole scripted match against the mocks: game start, offers, a single-card reroll, an unreadable card, picking, combat, the game losing connection, a second game, and several window sizes. It checks at every step that the overlay matches the cards and writes `build/rehearsal.json`. The report includes median, p95 and worst times from a drawn scene change to the matching panel update. It covers three and four cards and single-card changes. The offline fixture checks final Fit, including a purchase and a confirmed pick followed by a correction on the same offer. Live Fit performance and agreement with other tools remain unverified.

## First match checklist

1. `make app`, then `make self-test`. Every row should be ok, waiting or not run.
2. `make run`. Grant Screen Recording in **Setup** if asked, then quit and reopen Mayhem.
3. Choose **Demo mode**. Three badges should sit above the mock picker's cards.
4. Start League in borderless or windowed mode. The status changes from "Waiting for League" to "Client open".
5. Start an ARAM Mayhem game. The status shows "In game" with your champion.
6. At the first augment offer, scores appear along the top of the game window. They follow rerolls and go away about a second after the picker closes.
7. If anything is off, choose **Copy Diagnostics** straight away and keep what it copied.

## Troubleshooting

| Problem | Try |
| --- | --- |
| No **M** in the menu bar | The menu bar may be full. Quit another menu bar app, or run `make run` again |
| "Screen Recording permission needed" after granting it | Quit and reopen Mayhem. After a rebuild, remove Mayhem from the list in System Settings and add it again: an ad hoc signed app counts as new each build |
| Notes never appear in a game | Check the game is borderless or windowed, and that Mayhem's status says "In game". Then **Read cards now** from the menu, and **Copy Diagnostics** |
| Notes sit in the wrong place | Copy Diagnostics and open an issue with your resolution and window mode |
| Notes are too small or too large | Sizes follow the height of the game window: standard up to 800 points tall, growing to one and a half times at 1200 and above |
| A note is wrong | See [CONTRIBUTING.md](CONTRIBUTING.md) |
| Icons are grey squares | Icons download on first use. Without a connection Mayhem shows placeholders and works otherwise |
| Tiers say Unranked | The tier data could not be fetched or is for another patch. Mayhem's notes are for patch 26.24; once the tier source moves to a newer patch, tiers stay Unranked until the notes are updated. Fit still uses the bundled patch and may miss newer mechanics.|

## Commands

```sh
make app          # build build/Mayhem.app
make run          # build and open
make dogfood      # open the built app with the field trace and full log on, without rebuilding
make check        # content and docs checks, seconds
make ci           # everything CI runs
make test         # all tests, including the slow reader matrix
make self-test    # readiness checks as text
make rehearse     # scripted match without League, about four minutes
build/Mayhem.app/Contents/MacOS/Mayhem --read-image shot.png   # what the card reader sees in a saved picture
make screenshots  # redraw the pictures in docs/assets from demo mode
make clean
```

For changing the code or the notes, start with [AGENTS.md](AGENTS.md). Security notes are in [SECURITY.md](SECURITY.md).

## Lessons from other projects

Three open projects were read before the card reader was built. No code was taken except where the table says so.

| Project | What Mayhem took from it |
| --- | --- |
| [Wexi-LoL](https://github.com/Loeraw/Wexi-LoL) | Fixed card slots and per-slot tracking, adapted under MIT. Reading three known regions is steadier than searching the whole frame |
| [lol-overlay](https://github.com/minseop8787/lol-overlay) | Its two-stage reading: confirm the picker is open before reading any card, so ordinary game text is never taken for an offer. Mayhem gates on the picker heading. Not taken: augment tiers, and the League Client API it uses |
| [aram-mayhem-helper](https://github.com/CyberKird/aram-mayhem-helper) | The idea of champion tiers in champion select, and of builds that respond to items you own. Not taken: win and pick rates, and the League Client API it uses. Mayhem reads champion select from the screen instead |

## Legal

Mayhem is unofficial. It has no licence yet: all rights are reserved until one is chosen.

Mayhem isn't endorsed by Riot Games and doesn't reflect the views or opinions of Riot Games or anyone officially involved in producing or managing Riot Games properties. Riot Games, and all associated properties are trademarks or registered trademarks of Riot Games, Inc.

Mayhem was created under Riot Games' "Legal Jibber Jabber" policy using assets owned by Riot Games. Riot Games does not endorse or sponsor this project.

[Data: AramMeta](https://arammeta.com/en/?ref=mayhem). Mayhem is not affiliated with or endorsed by AramMeta.
