#!/bin/bash
# Rates the game's computer opponent: the Playdate build of Ethereal, limited
# the way each difficulty level limits it, plays a gauntlet against Stockfish
# at fixed Elo settings (UCI_LimitStrength), and tests/rating/rate.py turns
# the results into Elo. See tests/rating/README.md.
#
#   tests/rating/run_rating.sh [output-dir]
#
# Environment:
#   STOCKFISH, FASTCHESS  the programs (default: ~/.local/chess-tools/...)
#   ROUNDS       game pairs per engine and anchor (default 10: 20 games)
#   TC           Stockfish's time control (default 30+0.3); the Playdate
#                engine ignores the clock and searches to its limit
#   CONCURRENCY  games at once (default: CPU count - 2)
#   ANCHORS      Stockfish Elo settings (default "1320 1500 1700 1900 2100 2300 2500 2700")
#   CONFIGS      the Playdate engine's limits, as name:flag:value
set -u
cd "$(dirname "$0")/../.." || exit 1

TOOLS="$HOME/.local/chess-tools"
STOCKFISH="${STOCKFISH:-$TOOLS/stockfish-src/src/stockfish}"
FASTCHESS="${FASTCHESS:-$TOOLS/fastchess-src/fastchess}"
ROUNDS="${ROUNDS:-10}"
TC="${TC:-30+0.3}"
CONCURRENCY="${CONCURRENCY:-$(( $(sysctl -n hw.ncpu 2>/dev/null || nproc) - 2 ))}"
ANCHORS="${ANCHORS:-1320 1500 1700 1900 2100 2300 2500 2700}"
# the game's six levels (src/game/Levels.lua): depth limits for levels 1-3,
# node limits for 4-6. The first full run (README.md, "How Strong Is the
# Computer?") used a wider ladder:
#   CONFIGS="depth1:depth:1 depth2:depth:2 depth3:depth:3 depth5:depth:5
#     nodes1500:nodes:1500 nodes3000:nodes:3000 nodes6000:nodes:6000
#     nodes12000:nodes:12000 nodes24000:nodes:24000"
CONFIGS="${CONFIGS:-level1:depth:1 level2:depth:3 level3:depth:5 level4:nodes:1500 level5:nodes:4000 level6:nodes:12000}"

OUT="${1:-build/rating/$(date +%Y%m%d-%H%M%S)}"
mkdir -p "$OUT"

for tool in "$STOCKFISH" "$FASTCHESS"; do
    [ -x "$tool" ] || { echo "missing: $tool (see tests/rating/README.md)"; exit 1; }
done

ENGINE=build/rating/ethereal_uci
mkdir -p build/rating
# the same engine source and options as the game's build (Makefile)
clang -std=gnu11 -O2 -w -DNDEBUG -DETHEREAL_RAY_ATTACKS=1 -Ic -o "$ENGINE" \
    tests/rating/ethereal_uci.c c/ethereal_api.c c/engine_task.c c/ethereal/*.c -lm || exit 1

python3 tests/rating/make_openings.py src/engine/numbfish/books/Perfect2021.bin "$OUT/openings.epd" 400 12 || exit 1

args=()
seeds=0
for c in $CONFIGS; do
    IFS=: read -r name flag value <<< "$c"
    args+=(-engine "cmd=$PWD/$ENGINE" "name=$name" "args=--$flag $value")
    seeds=$((seeds + 1))
done
for elo in $ANCHORS; do
    args+=(-engine "cmd=$STOCKFISH" "name=sf$elo" option.UCI_LimitStrength=true "option.UCI_Elo=$elo")
done

echo "$seeds Playdate engine settings x $(echo $ANCHORS | wc -w | tr -d ' ') anchors x $((ROUNDS * 2)) games, $CONCURRENCY at a time; games in $OUT/games.pgn"
"$FASTCHESS" "${args[@]}" \
    -tournament gauntlet -seeds "$seeds" \
    -each tc="$TC" option.Threads=1 option.Hash=16 \
    -openings file="$OUT/openings.epd" format=epd order=random \
    -rounds "$ROUNDS" -repeat -concurrency "$CONCURRENCY" \
    -draw movenumber=40 movecount=8 score=10 \
    -resign movecount=4 score=1000 twosided=true \
    -maxmoves 300 \
    -recover \
    -pgnout file="$OUT/games.pgn" \
    > "$OUT/fastchess.log" 2>&1
status=$?
[ $status -eq 0 ] || { echo "fastchess exited with $status; see $OUT/fastchess.log"; tail -5 "$OUT/fastchess.log"; }

python3 tests/rating/rate.py "$OUT/games.pgn" | tee "$OUT/ratings.txt"
