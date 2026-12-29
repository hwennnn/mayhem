# Fit on patch 26.24

The first badge is computed locally. One immutable index loads at startup. Every offer uses only the in-memory index, the identified champion, the matched player's inventory, confirmed and optionally inferred augment IDs and a snapshot of any compatible aggregate evidence. Rerolls keep the same evidence until the picker closes. Inventory and confirmation edits take effect immediately on receipt. Item IDs take priority, including when names are localized. Rows with no ID may use an exact normalized English item name. Duplicates count once. Unrecognized items contribute nothing.

Use **M → Confirmed picks** after taking an augment. The latest cards are shortcuts, including after the picker closes. A checkmark means the pick is recorded. Selecting it again removes it. The full alphabetical list works after a missed read. Hover, disappearance, position and rerolls never confirm anything. Nothing is saved to disk. Short API interruptions retain picks for the tracker's ten-second grace period. A longer outage, a game clock rewind over five seconds, a champion or mode change, lost player identity, app restart or changing demo feeds clears the selection. Re-enter picks if necessary. The API provides no reliable match ID here.

## Experimental click inference

**M → Infer card clicks (experimental)** starts off each launch. It enables an in-memory check across matches without a prompt for each card. Turn it off to remove all unconfirmed guesses. **M → Inferred picks** lists the guesses separately. Confirm promotes a guess to confirmed. Remove clears it and blocks that ID for this match. A later manual confirmation can restore it. Inference cannot remove a confirmed pick. A confirmed spell transition promotes the same inferred ID. Both lists use the same bounded scoring terms, with duplicate IDs counted once.

The app requires the KIWI game mode, an exact tagged match to a unique local player, a known champion, fresh game data, an uncovered window belonging to the frontmost League gameplay process, and two recent exact three- or four-card reads with the picker heading. Supported window geometry must fit on one display, at least 960×600 points. A change of focus, display, geometry, identity, offer, capture health or match cancels the pending gesture.

While armed, the app checks [AppKit button snapshots](https://developer.apple.com/documentation/appkit/nsevent/pressedmousebuttons) with a 10 ms target interval on the live camera. Scheduling and window validation add delay. Only a potential left press needs a screen point. The point is compared in AppKit points against small interior zones, away from the edges, item column, scores and reroll controls. It is discarded on release or cancellation. No global listener, input injection, recording of positions, new grant or provider request. [ScreenCaptureKit click circles](https://developer.apple.com/documentation/screencapturekit/scstreamconfiguration/showmouseclicks) cannot establish a completed left press and release.

An idle sample, two down samples, a release within eight points and positive visual evidence during the press are required. Mayhem requests one [ScreenCaptureKit sample](https://developer.apple.com/documentation/screencapturekit/scscreenshotmanager/capturesamplebuffer(contentfilter:configuration:completionhandler:)) of the same window on the down edge. It uses the OCR resolution to preserve alignment, reads just the title rows and discards the buffer. Every slot fingerprint must match the exact recognized row. The frame presentation timestamp must fall within the observed hold, even if the frame arrived later. A complete exact OCR read begun during a hold of at least 35 ms remains independent evidence. The app never accepts a pre-click image alone. Two subsequent captures must show changed, nonuniform title regions, sparse gameplay text and no picker or shop signal. The first must begin within 550 ms of release and both must complete within 1.25 s. A reroll or another persistent offer invalidates the candidate. The app stops sampling on the first exit read.

These are fallible snapshots. They can miss a fast click, include synthesized state, miss a drag between samples or mistake an unrelated dismissal after a real press for a selection. An immediate transition before the fresh capture, missing heading, blank OCR, scoreboard, delayed animation or ambiguous text can cause a miss. The detector has only been exercised with synthetic button values. For a safe trial, enable it before play, use the normal picker, then compare the inferred list to your actual picks when convenient. Check a reroll separately. Remove any mistaken entry or turn the option off. No screenshot, trace or player data is needed.

Run `build/Mayhem.app/Contents/MacOS/Mayhem --rehearse-clicks` to compare the previous OCR path and the timestamped path on the same synthetic stage. This requires existing Screen Recording access, never prompts for it, and uses a clock for fake button states. It does not read the user’s mouse. It reports counts and timings only. Immediate closure on press and a gameplay click just after dismissal are intentionally indistinguishable without a positive in-press image, so both should yield no guess.

## Automatic spell evidence

The [Riot Live Client Data API](https://developer.riotgames.com/docs/lol) documents summoner spell names and raw keys. It does not document a picked-augment event. Blade Waltz grants a summoner spell. On patch 26.24 Mayhem looks for one complete offer containing that exact card and a baseline pair of distinct local spells, then two advancing game clocks after the picker closes with the same replacement and an unchanged other slot. Each gap must be at most four game seconds. The tagged Riot ID must match one player exactly. A process-local hash tracks continuity. No additional requests, stored frames, input monitoring or scoreboard reads are needed. Manual edits override detection for the match.

The spell must say `Blade Waltz` and the generated summoner spell display key must use `BladeWaltz` or `ARAM_BladeWaltz`. These are conditional fixture keys. Neither spelling nor a slot replacement is verified on a live Mac. If the client uses a different key or a separate button, this detector misses the pick. Other augments can use the optional click path or manual entry. To validate it, compare just the local slot names and raw keys before and twice after a known selection on the matching patch, including a reroll control, with identifiers removed. [Counterbuild](https://github.com/michadasis/Counterbuild) reports shared scoreboard icons and uses Windows input tracking for selections. An icon cannot establish ownership here.

## Calculation

Start at 5 and add the following whole-number terms. Clamp to 0–10. Equal values stay equal.

- Kit contributes at most one point either way. Traits come from the bundled profiles. The generated index collapses correlated traits and cancels opposing tags. Note wording, note weights, build list order and popularity have no influence.
- If available, the existing champion evidence buckets contribute −2 to +2. The pool needs at least 30 eligible rows. The provider's sample floor applies, comparison weights stop at four times median volume, and each effect shrinks by games divided by games plus 800. Overall evidence substitutes only when champion evidence is absent, with at most one point either way. Previous-patch blends are skipped for new overall imports. Cached evidence from earlier builds can retain the previous estimator for the same patch. Aggregate associations can still reflect player selection and match timing.
- Context takes one applicable adjustment per candidate. Owning a named upgrade target or every required quest item gives +3. Partial quest inventory contributes +1, including Heartsteel with unknown stacks. Matching stats, attack triggers or a confirmed enabling effect usually give +2. An item and a pick supplying the same signal cannot multiply it. Conversions, reduced health and partial crit overflow can cost 1–3 points. An unavailable ultimate, missing mana pool for a mana dependency or fully capped critical chance can cost 4 and cap Fit at 2. Nonstandard crit kits skip the cap rule. No deduction for merely lacking an item or having no recorded picks.
- A valid card with no kit or context term and no directional champion evidence shows **?** beside the score. This includes neutral 5 with no evidence. Unknown champion, unknown card or an invalid index gives no score. The model does not infer spell choice, acquired stacks, future purchases or play style.

## Inputs and limits

- [Data Dragon 16.24.1](https://ddragon.leagueoflegends.com/cdn/16.24.1/data/en_US/item.json) supplies numeric item stats, including 269 of 269 local IDs. 204 have a recognized signal. The bundled [champion file source](https://ddragon.leagueoflegends.com/cdn/16.24.1/data/en_US/champion.json) supplies resources. One empty resource is left unknown. Community Dragon augment IDs and source URLs are recorded in `base.json`. The index covers 173 champions and 288 IDs including variants. There are 3,193 nonzero kit entries across 85 distinct candidates. Many effects have no defensible kit-specific term.
- [Data: AramMeta](https://arammeta.com/en/?ref=mayhem) under [these terms](https://github.com/Lanternko/arammeta#data-use-terms). The 16.24 list checked on 2026-12-29 mapped 239 overall entries. One documented [Ahri detail](https://arammeta.com/api/champions/103.json) yielded 143 eligible entries. Details lack an independent patch stamp. A fresh matching list within 60 seconds gates new detail requests. Explicit mismatches are rejected. A separate champion-select cache remains independent. Fit allows four requests per patch including failures, typically covering two champion details. Other champions retain the offline index and any compatible overall evidence. No raw provider payload is shipped. The overlay passes through mouse clicks. Use the matching **Data: AramMeta** link in the M menu.
- [Data: arammayhem.com](https://arammayhem.com/data/) publishes [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) downloads. The 26.24 index release `website:20261228_170955:ebd0ef2d3a24` had 622 distinct champion/augment sets across 157 champions, 333 with multiple augments. 196 of 201 item rows matched local IDs. The combo and item rows have no independent patch stamp. Editorial tags are incomplete. Neither these combinations nor popularity are strength evidence. These tables are excluded.
- [OP.GG Ahri, 16.24](https://op.gg/lol/modes/aram-mayhem/ahri/augments) confirms the mode, patch and card presence. It supplies no verified ordering conditional on the same inventory and confirmed picks. Agreement remains unmeasured.

## Offline sample

`swift test --filter FitCoverageTests` draws eight offers per rarity per champion from the non-variant pool using seed 217. Each row covers 4,152 offers. Context uses the first two items from rotating build paths where available and two distinct sampled prior picks outside the offer. This tests mechanical coverage. It does not estimate live offer frequency or guarantee every random combination can occur.

| Cards | Context | Cards with directional evidence | Offers with any evidence | Tied highest | All tied |
| --- | --- | --- | --- | --- | --- |
| 3 | None | 1,010 / 12,456 | 940 | 3,354 | 3,212 |
| 3 | Items and picks | 1,571 / 12,456 | 1,384 | 2,907 | 2,774 |
| 4 | None | 1,356 / 16,608 | 1,189 | 3,197 | 2,963 |
| 4 | Items and picks | 2,123 / 16,608 | 1,740 | 2,607 | 2,412 |

## Reproduce

On the pinned patch run `python3 Scripts/build_fit.py`, or supply `--items /path/to/item.json` for a local pinned copy. The script validates source version, IDs and dependencies before replacing the generated index. For a new patch, refresh `base.json` with `python3 Scripts/build_data.py`, review the kit, item and prior-pick mechanics and update the explicit patch guard before rebuilding. A stale index fails the content readiness check.

```sh
swift run mayhem-sim --explain <<'JSON'
[{"champion":"Ahri","items":[],"confirmed":["Celestial Body"],"augments":["Eureka","Heavy Hitter","Recursion"]}]
JSON
```

The simulator uses the offline index and accepts exact augment IDs or English names for confirmed picks. Its explanation separates kit, baseline, context and the active mechanic. On Ahri this offer changes from 6, 5, 5 to 6, 7, 5 when Celestial Body supplies health. On Malphite, Big Brain, Heavy Hitter and Recursion move from 5, 6, 5 to 7, 6, 5 with Rabadon's Deathcap alone.

The frozen fixture in `Tests/MayhemCoreTests/Fixtures/fit.tsv` checks changes in the first card's margin over the second. The previous context-independent method predicts an unchanged margin in every case. Six cases expect no movement. Ten of the 37 pairs were reserved for a holdout. These directional mechanics checks cannot measure match outcomes or agreement with a provider.
