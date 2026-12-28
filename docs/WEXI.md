# What we took from Wexi-LoL

Wexi-LoL (MIT, https://github.com/Loeraw/Wexi-LoL, revision `9d13d2cd95f41b6670bbe623002d71e17479de6d`)
reads the same augment picker and has been used in real games. We ported its slot logic and compared
the rest piece by piece. Licence text and derived files: `THIRD_PARTY_NOTICES.md`.

The comparison is rerun by `ReaderMatrixTests` on drawn frames: 576 pickers (24 offers, nominal and
shifted layouts, 6 window sizes, 1x and 2x) and 36 negatives (shop, combat, scoreboard). Drawn frames
use a system font, so these numbers compare rules, not real-game accuracy.

| Rules | Pickers | Misses | Wrong | Negatives | False positives |
| --- | --- | --- | --- | --- | --- |
| Ours | 576 | 0 | 0 | 36 | 0 |
| Theirs, on the same recognised lines | 576 | 0 | 0 | 36 | 0 |
| Theirs, quick title-band pass only | 576 | 123 | 0 | 36 | 0 |

| Piece | Theirs | Ours | Decision | Evidence |
| --- | --- | --- | --- | --- |
| Slot geometry | Three columns, centres 26/50/74%, limits 38/62%, x within 12-88% | Columns inferred from whatever row was found | Theirs | Field-tested; all 576 frames land in the right slot, including shifted layouts |
| Title row | Three distinct titles at one height, more than 13% apart; else an exact partial row | Three matches at one height | Theirs | Equal on the matrix (0 misses, 0 false positives each); theirs also covers partial rows |
| Choice heading | Heading text allows a single exact title | None | Theirs, English headings only | `testHeadingAllowsASingleExactTitle` |
| Line filters | Confidence at least 0.5, fuzzy at least 0.65, height at least 0.8% | None | Theirs | `testLowConfidenceLinesNeedAnExactName` |
| Stability | Per slot: two matching frames, or an exact triple at once; neighbours kept | Whole offer compared between probes | Theirs | `WexiSlotsTests` |
| Slot states | Matched or missing | Matched, unreadable (cleared at once), empty (kept for 2 probes) | Ours, added on top | `testUnknownTitleMarksItsSlotUnreadable`, `testCoveredTitleLeavesItsSlotEmpty` |
| Fuzzy matching | One plain edit, text of 8+ characters, unique | Lookalike folding, up to 3 edits by length, runner-up margin | Both must agree | `testFuzzyNamesFollowTheStricterOfBothRules` |
| Exact matching | Normalised name or alias | Normalised name; ambiguous names rejected | Ours | No aliases in our data; equal on the matrix |
| Wrapped names | Joins two nearby lines in a column | Joins two or three stacked lines; each line used once | Ours | Equal on the matrix; three-line case in `testThreeLineAndVerticallyCentredNames` |
| Capture area | Quick pass on the 28-52% title band, then three column crops | One pass, 5-95% wide and 5-80% high | Ours | Their quick pass alone missed 123 of 576, mostly at 1x on small windows; it is only their first step, so this is not a verdict on their full pipeline |
| Recognition level | Fast first, accurate after | Accurate | Ours | Median 64 ms, worst 836 ms per frame on the matrix |
| Hidden-screen reset | Clears after 12 frames without a picker | Two negative probes hide, tracker owns timing | Ours | `SessionTrackerTests` |

Not used: their ratings data, champion-select automation, lobby scouting, update checker and icon loading.

Limits of this comparison: no real screenshots were available, so heading wording, title height and
font behaviour are taken from their constants, not measured by us.
