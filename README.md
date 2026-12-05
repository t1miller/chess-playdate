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
