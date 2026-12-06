# Chess For The Playdate

## Chess Engine
- [Ethereal] 12.75 by [Andrew Grant], in C (`c/ethereal`), adapted for the Playdate (single thread, small stack and memory; changes marked `PLAYDATE:`)
- Chess rules, notation and saving: a Lua port of [numbfish] by Dimitrios Danopoulos, itself built on [Sunfish] by [Thomas Ahle] (`src/engine/numbfish`)
- Opening book: Perfect2021, as shipped with numbfish

## How Strong Is the Computer?
In the game: Menu > new game > About.

| Level | Plays like | Rating | How it thinks |
|---|---|---|---|
| 1 | Beginner | 470 ± 130 | looks 1 half-move ahead |
| 2 | Novice | 885 ± 125 | looks 3 half-moves ahead |
| 3 | Casual player | 1265 ± 90 | looks 5 half-moves ahead |
| 4 | Club player | 1675 ± 70 | searches 1,500 positions a move |
| 5 | Strong club player | 2050 ± 85 | searches 4,000 positions a move |
| 6 | Expert | 2490 ± 70 | searches 12,000 positions a move |

Ratings are Elo on the **CCRL Blitz** scale (an engine rating list), with 95% intervals. They are not Lichess or FIDE ratings: engines at low settings make different mistakes than people, so read them as a rough guide. In timed games the computer thinks for less when its clock runs low, so it plays a bit below these there.

### How it was measured
The Playdate is about 1000x slower than a Mac, so thinking *time* can't be compared. Instead, the game's engine (Ethereal, compiled from the same sources and options as the game, with the same 2 MB hash) was given the same *amount of search* on a Mac as on the device: a fixed depth, or a fixed number of positions. The search checks its limits every 16 positions on both, so it picks the same moves.

[fastchess] played each setting against [Stockfish] 19 at eight fixed strengths (`UCI_LimitStrength`, `UCI_Elo` 1320 to 2700 in steps of about 200, at 30 s + 0.3 s a game). Each opening, a random 12-half-move line from the game's opening book, was played twice with colors swapped. The settings also played each other, which places the ones weaker than Stockfish's lowest setting. A maximum-likelihood Elo fit over all games, with Stockfish's settings held fixed, gives the ratings.

2,160 games (9 settings x 240: 160 against Stockfish, 80 against each other), plus 100 more for level 5's setting (4,000 positions) against Stockfish 1700-2500 once the new levels were chosen. Tools and how to rerun: `tests/rating/`.

### Results
| Setting | Rating | vs Stockfish 1320 | 1500 | 1700 | 1900 | 2100 | 2300 | 2500 | 2700 |
|---|---|---|---|---|---|---|---|---|---|
| depth 1 | 470 ± 130 | 1-0-19 | 0-0-20 | 0-0-20 | 0-0-20 | 0-0-20 | 0-0-20 | 0-0-20 | 0-0-20 |
| depth 2 | 440 ± 130 | 1-0-19 | 0-0-20 | 0-0-20 | 0-0-20 | 0-0-20 | 0-0-20 | 0-0-20 | 0-0-20 |
| depth 3 | 885 ± 125 | 2-1-17 | 0-0-20 | 0-0-20 | 0-0-20 | 0-0-20 | 0-0-20 | 0-0-20 | 0-0-20 |
| depth 5 | 1265 ± 90 | 9-1-10 | 3-1-16 | 2-0-18 | 0-0-20 | 0-1-19 | 0-0-20 | 0-0-20 | 0-0-20 |
| 1,500 positions | 1675 ± 70 | 16-0-4 | 11-0-9 | 10-0-10 | 6-0-14 | 1-0-19 | 1-2-17 | 1-0-19 | 0-1-19 |
| 3,000 positions | 1925 ± 70 | 19-0-1 | 17-0-3 | 13-0-7 | 8-2-10 | 4-1-15 | 4-0-16 | 4-4-12 | 1-1-18 |
| 4,000 positions (run separately) | 2050 ± 85 | | | 16-1-3 | 11-1-8 | 8-0-12 | 3-3-14 | 3-4-13 | |
| 6,000 positions | 2190 ± 70 | 19-0-1 | 19-0-1 | 16-1-3 | 12-0-8 | 15-0-5 | 9-1-10 | 6-0-14 | 1-0-19 |
| 12,000 positions | 2490 ± 70 | 20-0-0 | 20-0-0 | 18-0-2 | 19-0-1 | 15-2-3 | 14-1-5 | 10-2-8 | 5-5-10 |
| 24,000 positions | 2660 ± 80 | 20-0-0 | 20-0-0 | 19-0-1 | 19-0-1 | 15-0-5 | 16-1-3 | 18-1-1 | 7-5-8 |

Cells are wins-draws-losses for the setting. Raw games and tables: `build/rating/full-20261205/` (not committed; rerun to regenerate). Depth is in half-moves (one side's move).

Head to head, the settings did this (points out of 20):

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

### Findings
- **Depth 2 is no stronger than depth 1.** They split their games 10-10, and both won only 1 of 20 against Stockfish's weakest setting. Probably because both already follow captures to the end (the engine's quiescence search), so one more half-move rarely changes the move. The old levels 1 and 2 (depths 1 and 2) played the same game.
- **From depth 2 up, every two half-moves add about 400 points.** Depth 3 beat depth 2 20-0, and depth 5 beat depth 3 19-1.
- **The old levels had an 800-point hole between levels 4 and 5.** Level 4 (depth 5) rated about 1265; level 5 (4 s on the device, roughly 4,000-8,000 positions) about 2050-2300. Searching 1,500 positions already plays at about 1675.
- **Doubling the search adds about 250-300 points** (1,500 -> 3,000 -> 6,000 -> 12,000 positions: +250, +265, +300), then only about 170 from 12,000 to 24,000.
- **The two kinds of games agree.** Each setting beat the one with half its positions 15-18 out of 20, about what their rating gap predicts. Fitting only the games against Stockfish gives ratings within 35 points of the table for depth 3 and up (depths 1 and 2 can't be placed that way: they lost nearly every game to every Stockfish setting).
- **Few draws, no color bias.** About 3% of games were drawn, and the settings scored the same with white and black.
- **Searching positions, not seconds.** The old levels 5 and 6 thought for 4 and 8 seconds, so their strength depended on how fast the Playdate ran (the screen and the clock take time too). A position count plays identically everywhere, which is what lets the game state a rating.

### The new levels
The six levels are now chosen from these results to be evenly spaced, about 400 points apart (`src/game/Levels.lua`):

| Level | Before | Rating before | Now | Rating now |
|---|---|---|---|---|
| 1 | depth 1 | 470 | depth 1 | 470 |
| 2 | depth 2 | 440 | depth 3 | 885 |
| 3 | depth 3 | 885 | depth 5 | 1265 |
| 4 | depth 5 | 1265 | 1,500 positions | 1675 |
| 5 | 4 s | ~2050-2300 | 4,000 positions | 2050 |
| 6 | 8 s | ~2300-2550 | 12,000 positions | 2490 |

Each level also has a time cap (2-20 s) as a safety net; on the Playdate (roughly 1,000-2,000 positions a second while the screen updates) level 6 should take about 6-12 s a move (not yet timed on a device: its debug log shows the real times, see `tests/rating/README.md`).

### Engines tried
| Engine | Language | On the Playdate | Result |
|---|---|---|---|
| Jester | Lua (the game's original engine) | | numbfish scored 4.5 of 11 against it at equal time (Simulator), but Jester played an illegal move in one game; removed |
| sunfish | Lua | | used only for move hints; replaced by the legal-move list |
| numbfish (classical) | Lua port | ~210 positions/s, depth 4 in 6 s | ported with its rules; its rules and opening book are still used, its search was removed |
| **Ethereal 12.75** | C | ~1,000-2,000 positions/s, depth 6 in 1 s, depth 9 in 3 s | the computer opponent: 5-10x faster than the Lua engines; plays the same moves as the original, node for node |
| Stockfish 19 | C++ | not on the device | the yardstick for the ratings above (runs on a Mac) |

## License
The engines are GPL-3 (see `c/ethereal/LICENSE` and `src/engine/numbfish/LICENSE`), so the game as a whole is distributed under the GPL-3.

## Building
Needs the Playdate SDK and the ARM toolchain (`arm-none-eabi-gcc`) for device builds.
- `make` builds the C engine for the device and the Simulator, then the game into `Chess.pdx`
- `make simulator` builds for the Simulator only (faster)

The SDK's build rules expect the Lua sources in `Source/`, which is a symlink to `src/`.

## Playing the Computer
- While the computer thinks, the cell its move will go in shows three dots and a line along the bottom for how far along it is (positions searched out of the level's limit, depths done, or time).
- Levels 1-3 and book moves take a moment (0.5-1.5 s, at random) instead of answering instantly.
- **Learning mode** (Menu > new game > Learning mode) is for learning from the computer: while it thinks, dashed frames on the board show the move it's leaning towards, changing as it changes its mind; after it moves, a note under the move list says how far it looked and what it thinks of the position ("Saw 5 moves ahead / It's up 1.2 pawns", "Sees mate in 3", "Book move").

## Game Types
Menu > new game > vs Computer or Two Players asks for the game type:

| Type | Clock |
|---|---|
| No clock | untimed (undo and hints as before) |
| Bullet | 2 min + 1 s a move |
| Blitz | 5 min + 3 s a move |
| Rapid | 10 min + 5 s a move |
| Classical | 30 min + 20 s a move |

The clocks sit under the move list, white's on the left; the side to move's is shown inverted. As on Lichess, neither clock runs until both sides have moved once, and the increment is added after each move. Running out of time loses, unless the other side has only a king, or a king and one bishop or knight (then it's a draw). The computer plays at its difficulty level but thinks for less when its own clock is short. Timed games have no takebacks. The clocks stop while the system menu or the lobby is open and are kept with the saved game. Online games are untimed (correspondence).

## Online Play
Menu > new game > Online opens the lobby:
- **My Games**: your games, the ones waiting on you first.
- **Open Games**: games anyone can join.
- You can also start an open or private game, or join one with a 4-letter code.

Games are correspondence style. Each move goes to the server and the game asks for the opponent's reply while it's on screen, so you can play several games over days. In an online game, Menu > game options lets you resign, offer or accept a draw, or go back to the lobby. Leaving the lobby returns you to the game on your Playdate, which is kept while you play online.

The server is in `server/`: a Cloudflare Worker that checks every move (see `server/README.md` to run or deploy it). The game's side is in `src/online/`.

### Lichess
The lobby's **Lichess** tab plays real Lichess players through Lichess's [Board API]:
- **Link your account once:** the Playdate shows a web address and a code; open it on your phone, log in to Lichess and approve. The server keeps the access (encrypted) and passes moves to and from Lichess; "Unlink" on the tab, or revoking it on lichess.org, ends it. Lichess access lasts about a year, then the tab asks you to link again.
- **Find an opponent:** correspondence (3 or 7 days a move), rapid (10+0, 10+5, 15+10) or classical (30+0, 30+20), rated or casual. Lichess doesn't pair faster games through the Board API.
- **Challenge a friend** by Lichess username (blitz 5+3 is allowed here), and accept or decline challenges sent to you.
- **Your Lichess games**, including ones started on lichess.org, are listed and can be continued.
- Live games show Lichess's clocks, which Lichess keeps and uses to decide timeouts; the game checks for moves every 1.5 s. Menu > game options has draw, abort (before both sides have moved) and resign.
- Hints, learning mode and the opening book are off in Lichess games, as they are in all online games: Lichess's fair-play rules forbid engine help.

## Puzzles
Menu → new game → Puzzles has easy, medium and hard puzzles, 200 each, from the [Lichess puzzle database] (public domain, CC0). They are rated about 600–1200, 1300–1800 and 1900–2400, and each level runs from its easiest puzzle to its hardest. Progress is saved in `puzzles.json`, and the game you were playing stays saved until you go back to it.

`src/puzzles/*.txt` is made by `tools/make_puzzles.py` from the database's CSV (see the script for how). `tests/unit/Puzzles_test.lua` replays every puzzle with the game's rules.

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
- `tests/run_sim_tests.sh [output-dir]` builds a test copy of the game, runs `tests/sim` inside the Playdate Simulator, prints a report and saves screenshots. The test build uses its own bundle ID, so it never touches your real save or settings. To run the tests from two checkouts at once, give each its own with `SIM_TEST_BUNDLE_ID=<id>`.

## Example Game Play
![chessExample1](https://github.com/t1miller/chess-playdate/assets/10984030/04dc5ea0-ee95-476c-a888-45ff0443e838)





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
