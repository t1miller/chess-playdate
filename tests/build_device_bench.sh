#!/bin/bash
# Builds ChessBench.pdx: the engine benchmark (tests/device/bench_main.lua)
# with the C engine compiled for the Playdate and the Simulator. Sideload
# it to a Playdate (e.g. Simulator > Device > Upload Game to Device) and
# run it there; results appear on screen and in bench.json.
#
#   tests/build_device_bench.sh [output.pdx]
set -u
cd "$(dirname "$0")/.." || exit 1
REPO=$(pwd)
SDK=${PLAYDATE_SDK_PATH:-$HOME/Developer/PlaydateSDK}
OUT=${1:-$REPO/ChessBench.pdx}

WORK=$(mktemp -d "${TMPDIR:-/tmp}/chess-bench.XXXXXX")
cp -R src "$WORK/src"
rm -f "$WORK/src"/pdex.*
cp tests/device/bench_main.lua "$WORK/src/main.lua"
sed -i '' -e "s/^bundleID=.*/bundleID=com.trent.chess.bench/" -e "s/^name=.*/name=Chess Bench/" "$WORK/src/pdxinfo"

if ! make -s device_bin simulator_bin > "$WORK/make.log" 2>&1; then
    echo "C BUILD FAILED"; grep -E "error" "$WORK/make.log" | head -20; exit 1
fi
cp build/pdex.elf build/pdex.dylib "$WORK/src/"
rm -rf "$OUT"
"$SDK/bin/pdc" "$WORK/src" "$OUT" > "$WORK/pdc.log" 2>&1 || { cat "$WORK/pdc.log"; exit 1; }
echo "built $OUT"
ls "$OUT" | grep pdex
