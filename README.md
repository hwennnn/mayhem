# Mayhem

A small macOS overlay for League of Legends ARAM Mayhem. When the augment picker is open it shows, for each of the three cards, what the augment does and how it relates to the champion you are playing, plus a few build paths and general notes on rerolls.


The picture is demo mode. The picker in it is a drawn mock, not the game.

## What it does and does not do

- It reads the screen and the game's local Live Client Data API. Nothing else.
- It does not read game memory, inject code, send input, or change game files.
- It never says which card to choose. No win rates, pick rates, tiers or scores. The three notes always look the same and stay in screen order.
- Captured frames stay in memory. They are not saved and not sent anywhere. The app makes no network requests other than to the game on `127.0.0.1`.
- It only reads the game window, and only while the game is the frontmost app.

## Build and run

Needs macOS 14 or later and the Xcode command line tools.

    make app              # builds build/Mayhem.app
    make run              # builds and opens it
    make self-test        # the readiness checks as text
    make rehearse         # a scripted match against the built app, without League
    make test
    make demo-screenshot  # redraws docs/demo.png from demo mode
    make clean

Mayhem has no Dock icon. Look for the **M** in the menu bar.

| Menu item | What it does |
| --- | --- |
| Status line | No game, Loading, In game, or the cards it read |
| Open Mayhem | Opens the readiness window |
| Hide overlay / Show overlay | Turns the notes off and on |
| Read cards now | Reads the screen straight away instead of waiting for the next check |
| Demo mode | Opens a mock picker window and runs the normal reading path on it |
| Copy Diagnostics | Puts the diagnostics report on the clipboard |
| Screen Recording permission needed | Only shown while the permission is missing |

## Readiness check

The Mayhem window opens on first launch and from **Open Mayhem**. It lists what has to be true for the overlay to work:

| Row | What it tells you |
| --- | --- |
| Notes | The notes loaded: patch, number of augments and champions |
| Screen Recording | Granted or not, with a button that opens the right settings pane |
| League | Waiting for League, client open, game loading, or in game with mode and level. Waiting is normal, not an error |
| Capture test | One test picture of the game window: its size and scale. Needs the permission and a game on screen |
| Card reader self-test | Draws a mock picker in memory, reads it back, and shows how long that took |
| Overlay test | Runs demo mode for a few seconds and checks that three notes showed |

`make self-test` (or `Mayhem --self-test`) prints the same rows as text and exits 0 only when no row failed.

## Screen Recording permission

Mayhem finds the augment names by taking a picture of the League game window and reading the text in it. macOS only allows that with the Screen Recording permission.

1. Press **Open Screen Recording Settings** in the Mayhem window (or the menu item). System Settings opens at Privacy & Security, Screen & System Audio Recording.
2. Turn Mayhem on in the list.
3. Quit and reopen Mayhem. macOS only applies the permission to an app when it starts.

The app is signed ad hoc, so macOS treats each rebuild as a new app. After `make app` you may have to remove Mayhem from the list and add it again.

Demo mode needs no permission: the mock picture is handed to the reader in memory.

## Rehearsal

`make rehearse` runs the built app through a scripted match without League. It takes about four minutes and shows a mock game window with the notes on top while it runs.

- A fake Live Client server inside the app answers on `127.0.0.1` at a random port. The app's normal client talks to it. Nothing leaves the machine and no real game is contacted.
- A drawn "stage" window stands in for the game: picker, picker with one unreadable card, shop, combat, scoreboard and chat.
- The normal loop, card reader, notes and overlay run unchanged.
- The script covers: no game, API errors and timeouts, game start, offers at levels 3, 7 and 11, rerolls (one with a late, out-of-order reading), picking a card, the game not being in front, a missing permission, the API dropping for a short and a long time, a second game with another champion, and several window sizes.
- Every step checks that the notes match the cards on the stage, sit on the stage window, never take focus, and let clicks through. It ends with a table of results and timings and writes `build/rehearsal.json`. The exit code is non-zero if any check failed.

If Screen Recording is granted, the stage window is captured the same way the game would be. If not, the stage picture is drawn in memory instead and the report says that real capture was not exercised. The rehearsal never asks for the permission.

`Mayhem --rehearse --seed <number>` repeats a run with the same champions and augments.

## Diagnostics

**Copy Diagnostics** (menu and window) puts a short report on the clipboard. The same lines are kept in `~/Library/Logs/Mayhem/mayhem.log`.

It holds states, sizes and timings: permission state, whether the game answered and how fast, phase changes, capture size and scale, reading time and how many cards were found, when notes were shown or hidden and why, and version numbers. It holds no pictures, no text read from the screen, no player or champion names and no file paths.

## First match checklist

1. `make app`, then `make self-test`. Every row should be ok, waiting or not run.
2. `make run`. In the Mayhem window, grant Screen Recording if the row asks for it, then quit and reopen Mayhem.
3. Press **Run Overlay Test**. Three notes should appear over the mock picker for a few seconds.
4. Start League. Set the game to borderless or windowed mode. The League row moves from "Waiting for League" to "Client open".
5. Start an ARAM Mayhem game. After loading, the row says "In game" with the mode and your level, and the Capture test row shows the game window's size.
6. At the first augment offer the notes appear along the top of the game window and a panel on the left. They follow rerolls and go away about a second after the picker closes.
7. If something is off, choose **Copy Diagnostics** right away and keep what it copied.

Notes only show while the game is the frontmost app. With no game running Mayhem checks for one every five seconds and does nothing else.

## Tuning

- Notes and build paths: the JSON files in `Sources/MayhemCore/Resources`.
- Overlay sizes, spacing and the three card positions: `OverlayMetrics` in `Sources/Mayhem/OverlayLayout.swift`.

Mayhem is not endorsed by Riot Games and does not reflect the views or opinions of Riot Games or anyone officially involved in producing or managing Riot Games properties.
