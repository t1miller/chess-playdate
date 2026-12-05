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

# BENCH_OPT overrides the device compiler optimisation (default: the SDK's)
# -B rebuilds everything, so a changed OPT takes effect
# BENCH_ENGINE_OPTIONS overrides the Makefile's ETHEREAL_OPTIONS
ARGS="device_bin simulator_bin"
if [ -n "${BENCH_OPT:-}" ]; then
    make -s -B OPT="$BENCH_OPT" ETHEREAL_OPTIONS="${BENCH_ENGINE_OPTIONS-"-DETHEREAL_RAY_ATTACKS=1"}" $ARGS > "$WORK/make.log" 2>&1
else
    make -s -B ETHEREAL_OPTIONS="${BENCH_ENGINE_OPTIONS-"-DETHEREAL_RAY_ATTACKS=1"}" $ARGS > "$WORK/make.log" 2>&1
fi
if [ $? -ne 0 ]; then
    echo "C BUILD FAILED"; grep -E "error" "$WORK/make.log" | head -20; exit 1
fi
cp build/pdex.elf build/pdex.dylib "$WORK/src/"
rm -rf "$OUT"
"$SDK/bin/pdc" "$WORK/src" "$OUT" > "$WORK/pdc.log" 2>&1 || { cat "$WORK/pdc.log"; exit 1; }
echo "built $OUT"
ls "$OUT" | grep pdex
