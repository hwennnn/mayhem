# Contributing

Mayhem has no licence yet, so outside code cannot be merged for now. Issues are welcome, and so are corrections to notes.

## Reporting a wrong or missing note

Open an issue with:

1. The champion and the augment, as the game spells them.
2. The line Mayhem showed.
3. What is wrong with it, and where the game says so (tooltip text or patch notes).

A note states what an augment does and how it interacts with a kit. It never says whether to take the card: the letter on the badge comes from data, not from notes. Reports that ask for win rates or pick rates will be closed: Riot's rules forbid them and so does this project.

## Reporting a reading problem

If notes did not appear, appeared late, or showed for the wrong card:

1. Choose **Copy Diagnostics** in the Mayhem menu straight after it happens.
2. Paste it in the issue with your macOS version, display resolution, and whether the game was borderless or windowed.

The report holds states, sizes and timings only. Do not attach screenshots that show other players' names.

## Working on the code

`AGENTS.md` has the commands, the layout and the rules. In short: `make ci` must pass, the pull request stays a draft while it changes, and it says plainly what was and was not checked.
