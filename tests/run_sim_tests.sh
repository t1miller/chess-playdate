#!/bin/bash
# Runs the Simulator tests in tests/sim against the real game code.
#
#   tests/run_sim_tests.sh [output-dir]
#
# 1. Copies src/ to a temporary build folder, swaps in tests/sim/main.lua,
#    adds tests/sim/*.lua under simtests/, and gives the build its own
#    bundleID so it never touches the real game's save or settings.
# 2. Builds it with pdc and launches a separate Simulator instance.
# 3. The tests write results.json to the Simulator's data folder, save
#    screenshots to the output dir, and quit the Simulator.
# 4. Prints a report; exits non-zero on failure, crash or timeout.
#
# SIM_TEST_SRC=<dir> tests a different source folder instead of src/
# (e.g. a scratch copy with a deliberate bug, to check a test catches it).
# SIM_TEST_MAIN=<file> uses another entry point instead of tests/sim/main.lua.
#
# SIM_TEST_DEVICE=1 runs the tests on a connected, unlocked Playdate
# instead: the build gets the device engine too, is copied to the device
# and started with pdutil, and after SIM_TEST_DEVICE_WAIT seconds (default
# 240) the results are read back. Tests marked simulatorOnly are skipped
# there. Screenshots are Simulator only.
set -u
cd "$(dirname "$0")/.." || exit 1
REPO=$(pwd)

SDK=${PLAYDATE_SDK_PATH:-$HOME/Developer/PlaydateSDK}
PDC="$SDK/bin/pdc"
SIM="$SDK/bin/Playdate Simulator.app/Contents/MacOS/Playdate Simulator"
# SIM_TEST_BUNDLE_ID: a separate data folder, so two runs at once (e.g. the
# network test beside the normal tests) don't delete each other's results
BUNDLE_ID="${SIM_TEST_BUNDLE_ID:-com.trent.chess.simtest}"
DATA_DIR="$SDK/Disk/Data/$BUNDLE_ID"
TIMEOUT_SECONDS=${SIM_TEST_TIMEOUT:-300}

WORK=$(mktemp -d "${TMPDIR:-/tmp}/chess-simtest.XXXXXX")
OUT_DIR=${1:-$WORK/out}
mkdir -p "$OUT_DIR"
OUT_DIR=$(cd "$OUT_DIR" && pwd)

# assemble the test build
cp -R "${SIM_TEST_SRC:-src}" "$WORK/src"
cp "${SIM_TEST_MAIN:-tests/sim/main.lua}" "$WORK/src/main.lua"
mkdir -p "$WORK/src/simtests"
# the tests, plus any next to another entry point (e.g. tests/perf/)
MAIN_DIR=$(dirname "${SIM_TEST_MAIN:-tests/sim/main.lua}")
for f in tests/sim/*.lua "$MAIN_DIR"/*.lua; do
    case "$(basename "$f")" in *main.lua) ;; *) cp "$f" "$WORK/src/simtests/" ;; esac
done
# reference data: tests/fixtures/x.lua returns a table; on the Playdate it
# becomes SIM_FIXTURES["x"] (import doesn't pass return values back)
mkdir -p "$WORK/src/simtests/fixtures"
for f in tests/fixtures/*.lua; do
    name=$(basename "$f" .lua)
    { echo "SIM_FIXTURES = SIM_FIXTURES or {}"; sed "s/^return /SIM_FIXTURES[\"$name\"] = /" "$f"; } > "$WORK/src/simtests/fixtures/$name.lua"
done
sed -i '' -e "s/^bundleID=.*/bundleID=$BUNDLE_ID/" -e "s/^name=.*/name=Chess Tests/" "$WORK/src/pdxinfo"

# the C engine (c/) as a Simulator library (and for the device), next to
# the Lua code
TARGETS=simulator_bin
[ -n "${SIM_TEST_DEVICE:-}" ] && TARGETS="simulator_bin device_bin"
if ! make -s $TARGETS > "$WORK/make.log" 2>&1; then
    echo "C BUILD FAILED"
    grep -E "error" "$WORK/make.log" | head -20
    exit 1
fi
cp build/pdex.dylib "$WORK/src/"
[ -n "${SIM_TEST_DEVICE:-}" ] && cp build/pdex.elf "$WORK/src/"

# fixtures that aren't Lua (e.g. Ethereal's reference results) as Lua strings
for f in tests/fixtures/*.txt; do
    name=$(basename "$f" .txt)
    { echo "SIM_FIXTURES = SIM_FIXTURES or {}"; printf 'SIM_FIXTURES["%s"] = [==[\n' "$name"; cat "$f"; echo "]==]"; } > "$WORK/src/simtests/fixtures/$name.lua"
done

# no -k: data files like the opening book must be copied into the build
if ! "$PDC" "$WORK/src" "$WORK/ChessTests.pdx" > "$WORK/pdc.log" 2>&1; then
    echo "BUILD FAILED"
    cat "$WORK/pdc.log"
    exit 1
fi

finished() { grep -qE '"status" *: *"finished"' "$1" 2>/dev/null; }

if [ -n "${SIM_TEST_DEVICE:-}" ]; then
    PORT=$(ls /dev/cu.usbmodemPD* 2>/dev/null | head -1)
    [ -n "$PORT" ] || { echo "NO PLAYDATE: connect and unlock it"; exit 1; }
    PDUTIL="$SDK/bin/pdutil"
    VOL=/Volumes/PLAYDATE
    mount_device() {
        "$PDUTIL" "$PORT" datadisk > /dev/null 2>&1
        for _ in $(seq 1 60); do [ -d "$VOL/Data" ] && return 0; sleep 0.5; done
        echo "the Playdate's disk didn't mount"; return 1
    }
    mount_device || exit 1
    rm -rf "$VOL/Games/ChessTests.pdx" "$VOL/Data/$BUNDLE_ID"
    cp -R "$WORK/ChessTests.pdx" "$VOL/Games/ChessTests.pdx" && sync
    diskutil eject "$VOL" > /dev/null
    for _ in $(seq 1 60); do [ -e "$PORT" ] && [ ! -d "$VOL" ] && break; sleep 0.5; done
    sleep 2
    "$PDUTIL" "$PORT" run /Games/ChessTests.pdx > /dev/null 2>&1
    WAIT=${SIM_TEST_DEVICE_WAIT:-240}
    echo "running on the Playdate; reading results in ${WAIT}s"
    sleep "$WAIT"
    mount_device || exit 1
    DATA_DIR="$WORK/device-data"
    mkdir -p "$DATA_DIR"
    cp "$VOL/Data/$BUNDLE_ID/results.json" "$DATA_DIR/" 2>/dev/null
    tail -4 "$VOL/errorlog.txt" > "$DATA_DIR/errorlog-tail.txt" 2>/dev/null
    diskutil eject "$VOL" > /dev/null
    elapsed=0
    if ! finished "$DATA_DIR/results.json"; then
        echo "NOT FINISHED after ${WAIT}s (status: $(grep -oE '"status" *: *"[^"]*"' "$DATA_DIR/results.json" 2>/dev/null))"
        echo "end of the Playdate's error log:"; cat "$DATA_DIR/errorlog-tail.txt"
    fi
else
    # fresh data folder: no leftover saves, settings or results
    rm -rf "$DATA_DIR"

    "$SIM" "$WORK/ChessTests.pdx" "$OUT_DIR" > "$WORK/sim.log" 2>&1 &
    SIM_PID=$!

    elapsed=0
    while kill -0 $SIM_PID 2>/dev/null && ! finished "$DATA_DIR/results.json" && [ $elapsed -lt $((TIMEOUT_SECONDS * 2)) ]; do
        sleep 0.5
        elapsed=$((elapsed + 1))
    done
    # give the Simulator a moment to quit by itself, then make sure it's gone
    for _ in 1 2 3 4 5 6; do
        kill -0 $SIM_PID 2>/dev/null || break
        sleep 0.5
    done
    kill $SIM_PID 2>/dev/null
fi

if [ ! -f "$DATA_DIR/results.json" ]; then
    if [ $elapsed -ge $((TIMEOUT_SECONDS * 2)) ]; then
        echo "TIMED OUT after ${TIMEOUT_SECONDS}s with no results"
    else
        echo "NO RESULTS: the Simulator exited or crashed before the tests finished"
    fi
    exit 1
fi

python3 - "$DATA_DIR/results.json" "$OUT_DIR" <<'EOF'
import json, sys, os
results = json.load(open(sys.argv[1]))
out_dir = sys.argv[2]
for r in results.get("results", []):
    status = "PASS" if r["passed"] else "FAIL"
    print(f"{status}  {r['name']}  ({r['ms']} ms)")
    if not r["passed"]:
        for line in str(r.get("error", "")).splitlines():
            print("      " + line)
if results.get("fatalError"):
    print("FATAL ERROR (outside a test):")
    for line in results["fatalError"].splitlines():
        print("      " + line)
ran = len(results.get("results", []))
print(f"\n{results['passed']} passed, {results['failed']} failed, {ran}/{results['total']} ran")
shots = sorted(f for f in os.listdir(out_dir) if f.endswith(".png"))
if shots:
    print("screenshots in " + out_dir + ":")
    for s in shots:
        print("  " + s)
ok = results["failed"] == 0 and not results.get("fatalError") and ran == results["total"]
sys.exit(0 if ok else 1)
EOF
