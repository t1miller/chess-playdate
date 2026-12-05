# Chess For The Playdate

## Chess Engine
- [Ethereal] 12.75 by [Andrew Grant], in C (`c/ethereal`), adapted for the Playdate (single thread, small stack and memory; changes marked `PLAYDATE:`)
- Chess rules, notation and saving: a Lua port of [numbfish] by Dimitrios Danopoulos, itself built on [Sunfish] by [Thomas Ahle] (`src/engine/numbfish`)
- Opening book: Perfect2021, as shipped with numbfish

## License
The engines are GPL-3 (see `c/ethereal/LICENSE` and `src/engine/numbfish/LICENSE`), so the game as a whole is distributed under the GPL-3.

## Building
Needs the Playdate SDK and the ARM toolchain (`arm-none-eabi-gcc`) for device builds.
- `make` builds the C engine for the device and the Simulator, then the game into `Chess.pdx`
- `make simulator` builds for the Simulator only (faster)

The SDK's build rules expect the Lua sources in `Source/`, which is a symlink to `src/`.

## Online Play
Menu > new game > Online opens the lobby:
- **My Games**: your games, the ones waiting on you first.
- **Open Games**: games anyone can join.
- You can also start an open or private game, or join one with a 4-letter code.

Games are correspondence style. Each move goes to the server and the game asks for the opponent's reply while it's on screen, so you can play several games over days. In an online game, Menu > game options lets you resign, offer or accept a draw, or go back to the lobby. Leaving the lobby returns you to the game on your Playdate, which is kept while you play online.

The server is in `server/`: a Cloudflare Worker that checks every move (see `server/README.md` to run or deploy it). The game's side is in `src/online/`.

## User Interface
- [Lichess] for chess [pieces] and [sounds]
- a lot of help from posts on [playdate dev forum]

## Tests
- `tests/run_unit_tests.sh` runs the plain-Lua tests in `tests/unit` (needs Lua 5.4: `brew install lua`)
- `tests/run_c_tests.sh` builds the C engine for the desktop and checks it against the original Ethereal (`tests/c`)
- `tests/run_typecheck.sh` type-checks the Lua with LuaLS and the Playdate type definitions (`.luarc.json`; needs the sumneko.lua VS Code extension and `playdate-luacats`)
- `tests/build_device_bench.sh` builds `ChessBench.pdx`, an engine benchmark to run on a Playdate
- `cd server && npm test` tests the online-play server (see `server/README.md`)
- `tests/run_sim_tests.sh [output-dir]` builds a test copy of the game, runs `tests/sim` inside the Playdate Simulator, prints a report and saves screenshots. The test build uses its own bundle ID, so it never touches your real save or settings.

## Example Game Play
![chessExample1](https://github.com/t1miller/chess-playdate/assets/10984030/04dc5ea0-ee95-476c-a888-45ff0443e838)





[Ethereal]: <https://github.com/AndyGrant/Ethereal>
[Andrew Grant]: <https://www.chessprogramming.org/Andrew_Grant>
[numbfish]: <https://github.com/dimdano/numbfish>
[Sunfish]: <https://github.com/thomasahle/sunfish>
[Thomas Ahle]: <https://github.com/thomasahle>
[Lichess]: <https://lichess.org/>
[pieces]: <https://github.com/lichess-org/lila/tree/master/public/piece>
[sounds]: <https://github.com/lichess-org/lila/tree/master/public/sound>
[playdate dev forum]: <https://devforum.play.date/>
