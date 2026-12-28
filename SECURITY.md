# Security

## Reporting

This repository has no private reporting channel yet: GitHub's private vulnerability reporting is not switched on.

Until it is, open an issue that says only that you have a security report, with no details of the problem. The maintainer will arrange a private way to send them. Please do not post how to exploit something in a public issue.

## What Mayhem can reach

| Surface | What it does | Limit |
| --- | --- | --- |
| Screen Recording | Takes pictures of one window: the League game | Only while the game is the frontmost app. Frames stay in memory and are dropped after reading |
| `https://127.0.0.1:2999` | Reads game state from the game's own Live Client Data API | Read-only. The certificate must chain to Riot's published root, or the connection must be to exactly this host and port |
| `ddragon.leagueoflegends.com` | Downloads champion and item icons | Public files, cached on disk. No player data is sent |
| `arammeta.com` | Downloads champion tier data once per patch | One public file. No player data is sent. Only tier labels are kept |
| `~/Library/Logs/Mayhem` | Diagnostics | Numbers and fixed labels only, 256 KB at most |
| `~/Library/Caches/app.mayhem.overlay` | Icon and tier cache | Safe to delete |

Mayhem does not read game memory, inject code, send keyboard or mouse input, change game files, or use the League Client (LCU) API. It has no analytics and no account.

## Useful things to look for

- Any path where a captured frame or recognised text reaches disk, a log or the network.
- Any way to get the Live Client reader to trust a host or port other than `127.0.0.1:2999`.
- Text in the bundled content or a downloaded file that could show up in the overlay as pick advice or a win rate.
