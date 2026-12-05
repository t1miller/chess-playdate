#!/bin/bash
# Generate tests/fixtures/ethereal_reference.txt from the ORIGINAL Ethereal
# 12.75, so tests/c/ethereal_test.c can check that the Playdate build
# (c/ethereal) searches identically: same best move and node count at a
# fixed depth.
#
#   tests/tools/ethereal_reference.sh <ethereal-checkout-at-v12.75> [depth] > tests/fixtures/ethereal_reference.txt
#
# depth defaults to 9; tests/fixtures/ethereal_reference_d6.txt (depth 6) is
# the quicker set used on a real Playdate.
#
# Each output line is "fen|depth|bestmove|nodes".
set -eu
SRC="$1/src"
BIN=$(mktemp -d)/ethereal
clang -std=gnu11 -O2 -w -DNDEBUG -o "$BIN" "$SRC"/*.c "$SRC"/pyrrhic/tbprobe.c -lm -lpthread

DEPTH=${2:-9}
while IFS= read -r fen; do
    [ -z "$fen" ] && continue
    out=$(printf 'uci\nucinewgame\nposition fen %s\ngo depth %d\n' "$fen" "$DEPTH" \
        | (cat; sleep 3) | "$BIN")
    best=$(echo "$out" | awk '/^bestmove/ {print $2}')
    nodes=$(echo "$out" | grep "^info depth $DEPTH " | tail -1 | sed 's/.* nodes \([0-9]*\).*/\1/')
    echo "$fen|$DEPTH|$best|$nodes"
done <<'EOF'
rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1
rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1
r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1
8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1
r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1
1k1r4/pp1b1R2/3q2pp/4p3/2B5/4Q3/PPP2B2/2K5 b - - 0 1
3r1k2/4npp1/1ppr3p/p6P/P2PPPP1/1NR5/5K2/2R5 w - - 0 1
2q1rr1k/3bbnnp/p2p1pp1/2pPp3/PpP1P1P1/1P2BNNP/2BQ1PRK/7R b - - 0 1
rnbqkb1r/p3pppp/1p6/2ppP3/3N4/2P5/PPP1QPPP/R1B1KB1R w KQkq - 0 1
r1b2rk1/2q1b1pp/p2ppn2/1p6/3QP3/1BN1B3/PPP3PP/R4RK1 w - - 0 1
2r3k1/pppR1pp1/4p3/4P1P1/5P2/1P4K1/P1P5/8 w - - 0 1
4b3/p3kp2/6p1/3pP2p/2pP1P2/4K1P1/P3N2P/8 w - - 0 1
8/8/8/8/8/5k2/8/5K1R w - - 0 1
8/P6k/8/8/8/8/8/K7 w - - 0 1
7K/8/6k1/8/8/8/8/1q6 b - - 0 1
EOF
