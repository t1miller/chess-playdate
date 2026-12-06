# Rating the computer opponent

How strong is each difficulty level? `run_rating.sh` plays the game's engine
(the Playdate build of Ethereal, `c/`) against Stockfish set to fixed Elo
ratings, and works out a rating for each setting from the results.

## The idea

A Mac is far faster than the Playdate, so the engine can't just be given
the same thinking time on a Mac. Instead it's given the same
*amount of search*, which is how the game's levels are defined
(`src/game/Levels.lua`):

- **Levels 1-3** stop at a fixed depth (1, 3, 5 half-moves).
- **Levels 4-6** stop after a fixed number of positions (1,500, 4,000,
  12,000). The search checks the count every 16 positions, on the Mac and
  on the Playdate alike, so the moves should be the same on both:
  `verify_device.sh` checks that against a real Playdate's moves (see
  `LICHESS.md`).

`ethereal_uci.c` wraps the engine in UCI (the protocol chess tools use to
drive engines) with those limits; it's compiled from the same sources and
options as the game, with the game's 2 MB hash.

The anchors are Stockfish with `UCI_LimitStrength`. Its `UCI_Elo` (1320-3190)
is calibrated to **CCRL Blitz** ratings, an engine rating list. That's not
the same scale as human ratings on Lichess or FIDE: treat the results as a
rough guide to human strength, not a conversion.

Openings are 12-ply random walks through the game's own opening book
(`make_openings.py`), each played twice with colors swapped.

## Setup

Needs Stockfish and fastchess (a match runner) built in `~/.local/chess-tools`:

```sh
mkdir -p ~/.local/chess-tools && cd ~/.local/chess-tools
git clone --depth 1 --branch sf_19 https://github.com/official-stockfish/Stockfish.git stockfish-src
git clone --depth 1 --branch v1.8.3-alpha https://github.com/Disservin/fastchess.git fastchess-src
SDK=$(xcrun --show-sdk-path)
make -C stockfish-src/src -j build ARCH=apple-silicon \
    EXTRACXXFLAGS="-nostdinc++ -isystem $SDK/usr/include/c++/v1"   # downloads Stockfish's network file
make -C fastchess-src -j CXX="g++ -nostdinc++ -isystem $SDK/usr/include/c++/v1"
```

(The `-nostdinc++ -isystem` part works around this Mac's Command Line Tools,
whose own C++ header folder is an incomplete leftover that hides the SDK's.)

Plus python-chess (`pip3 install chess`) for the openings. `STOCKFISH=` and
`FASTCHESS=` point the script at copies elsewhere.

## Running

```sh
tests/rating/run_rating.sh            # results in build/rating/<date>/
```

The defaults (the 6 levels x 8 anchors x 20 games, Stockfish at 30+0.3, plus
the levels' games against each other) take about an hour and a half on a
10-core Mac. `ROUNDS`, `TC`, `ANCHORS`, `CONFIGS` and `CONCURRENCY` change
them (see the top of the script). Each setting's rating comes with a 95%
interval; 160 games give about ±50-70. The settings also play each other,
which rates a setting weaker than Stockfish's lowest (1320) through the ones
above it.

To rate the levels on a real Playdate against other Lichess bots instead,
see `LICHESS.md`.

The results of the first run, and what they say, are in the main README
("How Strong Is the Computer?").

`rate.py games.pgn` recomputes the table from the games.

## How long the levels think on the device

Levels 4-6 search a fixed number of positions, so on the Playdate the time
per move varies (it searches roughly 1,000-2,000 positions a second while
the screen keeps updating). Each level also has a time cap in
`Levels.lua`, well above that. To see the real times, play the computer at
that level, mount the Playdate (`pdutil <port> datadisk`) and read
`Data/com.trent.chess/debuglog.json`, whose computer moves read
"depth D, N nodes, T ms". If a level's moves hit its cap, it played weaker
than its rating.
