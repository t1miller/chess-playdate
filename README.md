# Chess For The Playdate

![A three-minute tour of the game](docs/media/showcase.gif)

## Chess Engine
- [Ethereal] 12.75 by [Andrew Grant], in C (`c/ethereal`), adapted for the Playdate (single thread, small stack and memory; changes marked `PLAYDATE:`). It searches roughly 1,000-2,000 positions a second on the device while the screen updates, and plays the same moves as the original Ethereal node for node (`tests/run_c_tests.sh`).
- Chess rules, notation and saving: a Lua port of [numbfish] by Dimitrios Danopoulos, itself built on [Sunfish] by [Thomas Ahle] (`src/engine/numbfish`)
- Opening book: Perfect2021, as shipped with numbfish

## How Strong Is the Computer?
In the game: Menu > new game > About.

| Level | Plays like | Rating | Search per move | Time cap |
|---|---|---|---|---|
| 1 | Beginner | 470 ± 130 | 1 half-move deep | 2 s |
| 2 | Novice | 885 ± 125 | 3 half-moves deep | 3 s |
| 3 | Casual player | 1265 ± 90 | 5 half-moves deep | 4 s |
| 4 | Club player | 1675 ± 70 | 1,500 positions | 5 s |
| 5 | Strong club player | 2050 ± 85 | 4,000 positions | 10 s |
| 6 | Expert | 2490 ± 70 | 12,000 positions | 20 s |

Ratings are CCRL Blitz Elo (an engine rating list) with 95% intervals, not Lichess or FIDE ratings; weak engines make different mistakes than people, so treat them as a rough guide. Each level searches a fixed depth or a fixed number of positions, so it plays the same on any Playdate regardless of speed; the time cap is only a safety net. In timed games the computer thinks less when its clock is low, so it plays a little below these ratings. The levels are defined in `src/game/Levels.lua`.

### Methodology
1. **Same search, not same time.** Each level's limit (depth or position count) is applied to the game's own engine, compiled from the same sources and options with the same 2 MB hash, wrapped in UCI (`tests/rating/ethereal_uci.c`) and run on a Mac. The search checks its limits every 16 positions on both machines, so it picks the same moves as on the Playdate.
2. **Anchors.** [Stockfish] 19 with `UCI_LimitStrength`, at `UCI_Elo` 1320, 1500, 1700, 1900, 2100, 2300, 2500 and 2700 (calibrated to CCRL Blitz), at 30 s + 0.3 s a game.
3. **Openings.** Random 12-half-move lines through the game's opening book (`tests/rating/make_openings.py`), each played twice with colors swapped.
4. **Matches.** [fastchess] plays every setting 20 games against each anchor and 20 games against each other setting. The settings between levels (depth 2; 3,000, 6,000 and 24,000 positions) map out the strength curve, and the games among settings place the ones weaker than Stockfish's lowest anchor.
5. **Fit.** A maximum-likelihood Elo fit over all games, with the anchors' ratings held fixed, gives each rating and its 95% interval (`tests/rating/rate.py`).

2,160 games (1,440 against Stockfish, 720 between settings), plus 100 games for the 4,000-position setting against anchors 1700-2500. To rerun: `tests/rating/run_rating.sh` (setup in `tests/rating/README.md`).

### Results against Stockfish
| Setting | Rating | vs SF 1320 | 1500 | 1700 | 1900 | 2100 | 2300 | 2500 | 2700 |
|---|---|---|---|---|---|---|---|---|---|
| depth 1 (level 1) | 470 ± 130 | 1-0-19 | 0-0-20 | 0-0-20 | 0-0-20 | 0-0-20 | 0-0-20 | 0-0-20 | 0-0-20 |
| depth 2 | 440 ± 130 | 1-0-19 | 0-0-20 | 0-0-20 | 0-0-20 | 0-0-20 | 0-0-20 | 0-0-20 | 0-0-20 |
| depth 3 (level 2) | 885 ± 125 | 2-1-17 | 0-0-20 | 0-0-20 | 0-0-20 | 0-0-20 | 0-0-20 | 0-0-20 | 0-0-20 |
| depth 5 (level 3) | 1265 ± 90 | 9-1-10 | 3-1-16 | 2-0-18 | 0-0-20 | 0-1-19 | 0-0-20 | 0-0-20 | 0-0-20 |
| 1,500 positions (level 4) | 1675 ± 70 | 16-0-4 | 11-0-9 | 10-0-10 | 6-0-14 | 1-0-19 | 1-2-17 | 1-0-19 | 0-1-19 |
| 3,000 positions | 1925 ± 70 | 19-0-1 | 17-0-3 | 13-0-7 | 8-2-10 | 4-1-15 | 4-0-16 | 4-4-12 | 1-1-18 |
| 4,000 positions (level 5) | 2050 ± 85 | | | 16-1-3 | 11-1-8 | 8-0-12 | 3-3-14 | 3-4-13 | |
| 6,000 positions | 2190 ± 70 | 19-0-1 | 19-0-1 | 16-1-3 | 12-0-8 | 15-0-5 | 9-1-10 | 6-0-14 | 1-0-19 |
| 12,000 positions (level 6) | 2490 ± 70 | 20-0-0 | 20-0-0 | 18-0-2 | 19-0-1 | 15-2-3 | 14-1-5 | 10-2-8 | 5-5-10 |
| 24,000 positions | 2660 ± 80 | 20-0-0 | 20-0-0 | 19-0-1 | 19-0-1 | 15-0-5 | 16-1-3 | 18-1-1 | 7-5-8 |

Cells are wins-draws-losses for the setting.

### Results between settings
Points out of 20 for the row's setting:

| | depth 1 | depth 2 | depth 3 | depth 5 | 1.5k | 3k | 6k | 12k | 24k |
|---|---|---|---|---|---|---|---|---|---|
| **depth 1** | | 10 | 2 | 0 | 0 | 0 | 0 | 0 | 0 |
| **depth 2** | 10 | | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| **depth 3** | 18 | 20 | | 1 | 0 | 0 | 0 | 0 | 0 |
| **depth 5** | 20 | 20 | 19 | | 0 | 0 | 0 | 0 | 0 |
| **1.5k** | 20 | 20 | 20 | 20 | | 3 | 1 | 0 | 0 |
| **3k** | 20 | 20 | 20 | 20 | 17 | | 2 | 0 | 0 |
| **6k** | 20 | 20 | 20 | 20 | 19 | 18 | | 3 | 0 |
| **12k** | 20 | 20 | 20 | 20 | 20 | 20 | 17 | | 5 |
| **24k** | 20 | 20 | 20 | 20 | 20 | 20 | 20 | 15 | |

### What the results show
- **Depth 2 plays like depth 1** (10-10 head to head; both already follow captures to the end), so level 2 uses depth 3.
- **From depth 2 up, every two extra half-moves add about 400 points.**
- **Doubling the positions searched adds about 250-300 points** (1,500 -> 3,000 -> 6,000 -> 12,000: +250, +265, +300), then about 170 from 12,000 to 24,000. The levels are spaced about 400 points apart along this curve.
- **The two kinds of games agree.** Fitting only the games against Stockfish gives ratings within 35 points of the table for depth 3 and up.
- **Few draws, no color bias.** About 3% of games were drawn, and every setting scored the same with white and black.

## License
The engines are GPL-3 (see `c/ethereal/LICENSE` and `src/engine/numbfish/LICENSE`), so the game as a whole is distributed under the GPL-3.

## Building
Needs the Playdate SDK and the ARM toolchain (`arm-none-eabi-gcc`) for device builds.
- `make` builds the C engine for the device and the Simulator, then the game into `Chess.pdx`
- `make simulator` builds for the Simulator only (faster)

The SDK's build rules expect the Lua sources in `Source/`, which is a symlink to `src/`.

## Releases
Releases are on the [Releases] page, as tags `vX.Y.Z`. Each has `Chess-vX.Y.Z.pdx.zip` to sideload at [play.date/account/sideload][sideload]; to build one from source, `git checkout vX.Y.Z && make`. There is one version of the game: the same bundle ID (`com.trent.chess`), version and build number on GitHub, the Catalog and itch.io, so any of them updates the same install. `CHANGELOG.md` lists what each release changed.

How a release is made:
1. All changes reach `main` through pull requests, which need the **Tests** and **Build** checks to pass (`.github/workflows/ci.yml`).
2. **Actions > Cut release > Run workflow** (or `gh workflow run cut-release.yml -f bump=minor`), choosing patch, minor or major. It sets the new version in `src/pdxinfo` and raises its `buildNumber` by one, adds the pull requests merged since the last release to `CHANGELOG.md` (`tools/cut_release.sh`) and opens a "Release vX.Y.Z" pull request. It bumps the last release's tag, or before the first tag the version in `src/pdxinfo`.
3. Run the Simulator tests and try the pull request's build (its CI run's **Chess.pdx** artifact) on a Playdate, then merge.
4. Merging tags the commit `vX.Y.Z` and publishes the GitHub Release with the changelog entry and the `.pdx.zip` (`.github/workflows/publish-release.yml`). The same `.pdx` goes to the Catalog and itch.io.

`tools/build_release.sh` builds that package locally into `build/release/`: the game for the device, exactly as `src/pdxinfo` describes it.

To fix a release when `main` already has unreleased changes, branch `release/X.Y` from the `vX.Y.Z` tag, merge the fix there through a pull request, build and release it by hand (`tools/build_release.sh`, `gh release create`), then bring the fix into `main` as well.

The online-play server isn't released this way: there is one server for every copy of the game, so its changes must keep older releases working.

## Playing the Computer
- While thinking, the computer's move cell shows three dots and a progress line.
- Levels 1-3 and book moves pause 0.5-1.5 s instead of answering instantly.
- **Learning mode** (Menu > new game) frames the move the computer is leaning towards as it thinks, then notes how far it looked and how it rates the position.

## Game Types
Menu > new game > vs Computer or Two Players asks for the game type:

| Type | Clock |
|---|---|
| No clock | untimed, with undo and hints |
| Bullet | 2 min + 1 s a move |
| Blitz | 5 min + 3 s a move |
| Rapid | 10 min + 5 s a move |
| Classical | 30 min + 20 s a move |

Clocks start after both sides' first move, as on Lichess. Running out of time loses, unless the opponent can't mate (draw). Timed games have no takebacks; clocks pause in menus and are saved with the game.

## Online Play
Menu > new game > Online opens the lobby:
- **My Games**: your games, the ones waiting on you first.
- **Open Games**: games anyone can join.
- You can also start an open or private game, or join one with a 4-letter code.
- The header shows who else is around, e.g. "3 others online, 1 looking". "Online" means the player's Playdate talked to the server in the last 2 minutes. "Looking" means one of those players has an open game waiting for an opponent. Lichess players aren't counted: Lichess's API doesn't say how many people are seeking.

Games are untimed correspondence, so you can play several over days. Menu > game options has resign, draw and back to lobby; your offline game is kept meanwhile. The server (`server/`) is a Cloudflare Worker that checks every move; the client is `src/online/`.

### Lichess
The lobby's **Lichess** tab plays real Lichess players through Lichess's [Board API]:
- **Link once:** scan the QR code or open the address, log in and approve. The server stores the token encrypted; it lasts about a year. "Unlink" ends it.
- **Find an opponent:** correspondence (3 or 7 days), rapid or classical, rated or casual (the Board API doesn't pair faster games).
- **Challenge a friend** by username (blitz 5+3 allowed), or answer challenges.
- **Your games**, including ones started on lichess.org, can be continued.
- Hints, learning mode and the book are off online (Lichess forbids engine help).

## Puzzles
Menu > new game > Puzzles: 200 each of easy (600-1200), medium (1300-1800) and hard (1900-2400) from the [Lichess puzzle database] (CC0), easiest first. Progress is saved in `puzzles.json`. Generated by `tools/make_puzzles.py`.

## Reporting a Problem
Menu > new game > Report a problem sends a bug report to the online-play server. Players can add an optional description (up to 500 characters) with the keyboard.
- **What's sent:** the description; the game's version and build; the SDK and whether it's the Simulator; battery, memory, mode and position; and the game's saved files: the event log (`debuglog.json`), the previous session's log, `session.json`, `gameSave.json`, `settings.json`, `puzzles.json` and `online.json`.
- **What isn't sent:** the online login token is removed from `online.json` before sending. Neither the server nor the report records an IP address.
- **Crashes:** the event log is written to disk at most once a second. At launch, the last session's log is kept as `debuglog-previous.json`, so a crash isn't overwritten by the next session. A Lua error is logged with its traceback and written straight away. `session.json` notes whether the last session closed cleanly, and a report after an unclean exit is marked as "after a crash".
- **Without wifi:** the screen explains how to copy the same files with Settings > System > Reboot to Data Disk.
- **Where reports go:** the server keeps them for 90 days, emails them with the files attached, and `cd server && npm run reports` downloads them (see `server/README.md`). The code is in `src/debug/BugReport.lua`, `src/ui/ReportScreen.lua` and `server/src/reports.ts`.

## User Interface
- [Lichess] for chess [pieces] and [sounds]
- a lot of help from posts on [playdate dev forum]

## Tests
- `tests/run_unit_tests.sh` runs the plain-Lua tests in `tests/unit` (needs Lua 5.4: `brew install lua`)
- `tests/run_c_tests.sh` builds the C engine for the desktop and checks it against the original Ethereal (`tests/c`)
- `tests/run_typecheck.sh` type-checks the Lua with LuaLS and the Playdate type definitions (`.luarc.json`; needs the sumneko.lua VS Code extension and `playdate-luacats`)
- `tests/build_device_bench.sh` builds `ChessBench.pdx`, an engine benchmark to run on a Playdate
- `cd server && npm test` tests the online-play server (see `server/README.md`)
- `tests/rating/run_rating.sh` rates each difficulty level against Stockfish (see `tests/rating/README.md` and "How Strong Is the Computer?" above)
- `tests/run_sim_tests.sh [output-dir]` builds a test copy of the game, runs `tests/sim` inside the Playdate Simulator, prints a report and saves screenshots. Uses its own bundle ID (override with `SIM_TEST_BUNDLE_ID=<id>` to run two checkouts at once).
- `tools/make_showcase.sh` plays a scripted tour of the game (`tests/showcase`) in the Simulator and records it as `docs/media/showcase.gif` (needs ffmpeg); the screenshots in `docs/media/screenshots` are from `tests/run_sim_tests.sh`

## Screenshots
| | | |
|---|---|---|
| <img src="docs/media/screenshots/play-computer.png" width="260" alt="Playing the computer"><br>Playing the computer | <img src="docs/media/screenshots/play-black.png" width="260" alt="Playing black: the board turns"><br>Playing black: the board turns | <img src="docs/media/screenshots/difficulty.png" width="260" alt="Six levels, each rated"><br>Six levels, each rated |
| <img src="docs/media/screenshots/new-game.png" width="260" alt="New game"><br>New game | <img src="docs/media/screenshots/about-ratings.png" width="260" alt="How strong each level is"><br>How strong each level is | <img src="docs/media/screenshots/thinking.png" width="260" alt="The computer thinking"><br>The computer thinking |
| <img src="docs/media/screenshots/learning-considering.png" width="260" alt="Learning mode: the move it's considering"><br>Learning mode: the move it's considering | <img src="docs/media/screenshots/learning-coach-note.png" width="260" alt="Learning mode: why it moved"><br>Learning mode: why it moved | <img src="docs/media/screenshots/game-types.png" width="260" alt="Game types"><br>Game types |
| <img src="docs/media/screenshots/timed-game.png" width="260" alt="Blitz against the computer"><br>Blitz against the computer | <img src="docs/media/screenshots/out-of-time.png" width="260" alt="Out of time"><br>Out of time | <img src="docs/media/screenshots/two-players.png" width="260" alt="Two players"><br>Two players |
| <img src="docs/media/screenshots/puzzle-levels.png" width="260" alt="Puzzle levels"><br>Puzzle levels | <img src="docs/media/screenshots/puzzle.png" width="260" alt="A puzzle"><br>A puzzle | <img src="docs/media/screenshots/puzzle-hint.png" width="260" alt="A hint"><br>A hint |
| <img src="docs/media/screenshots/puzzle-solved.png" width="260" alt="Solved"><br>Solved | <img src="docs/media/screenshots/you-won.png" width="260" alt="Checkmate"><br>Checkmate | <img src="docs/media/screenshots/online-lobby.png" width="260" alt="Online: your games"><br>Online: your games |
| <img src="docs/media/screenshots/online-open-games.png" width="260" alt="Online: open games"><br>Online: open games | <img src="docs/media/screenshots/online-game.png" width="260" alt="An online game"><br>An online game | <img src="docs/media/screenshots/lichess-link.png" width="260" alt="Linking Lichess"><br>Linking Lichess |
| <img src="docs/media/screenshots/lichess-tab.png" width="260" alt="Lichess: games and challenges"><br>Lichess: games and challenges | <img src="docs/media/screenshots/lichess-seeking.png" width="260" alt="Finding a Lichess opponent"><br>Finding a Lichess opponent | <img src="docs/media/screenshots/lichess-game.png" width="260" alt="A Lichess game with its clocks"><br>A Lichess game with its clocks |
| <img src="docs/media/screenshots/report-problem.png" width="260" alt="Report a problem"><br>Report a problem | <img src="docs/media/screenshots/report-typing.png" width="260" alt="Describing the problem"><br>Describing the problem | <img src="docs/media/screenshots/report-sent.png" width="260" alt="Report sent, with its code"><br>Report sent, with its code |


[Ethereal]: <https://github.com/AndyGrant/Ethereal>
[Andrew Grant]: <https://www.chessprogramming.org/Andrew_Grant>
[numbfish]: <https://github.com/dimdano/numbfish>
[Sunfish]: <https://github.com/thomasahle/sunfish>
[Thomas Ahle]: <https://github.com/thomasahle>
[Lichess]: <https://lichess.org/>
[Lichess puzzle database]: <https://database.lichess.org/#puzzles>
[pieces]: <https://github.com/lichess-org/lila/tree/master/public/piece>
[sounds]: <https://github.com/lichess-org/lila/tree/master/public/sound>
[playdate dev forum]: <https://devforum.play.date/>
[Board API]: <https://lichess.org/api#tag/Board>
[fastchess]: <https://github.com/Disservin/fastchess>
[Stockfish]: <https://stockfishchess.org/>
[Releases]: <https://github.com/t1miller/chess-playdate/releases>
[sideload]: <https://play.date/account/sideload/>
