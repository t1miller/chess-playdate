#!/bin/bash
# Builds the Ethereal engine (c/) for the desktop and runs tests/c.
set -u
cd "$(dirname "$0")/.." || exit 1

OUT=$(mktemp -d "${TMPDIR:-/tmp}/chess-ctest.XXXXXX")
status=0
# with the Playdate speed-ups (as the game builds it) and without (as
# Ethereal ships); both must match the original Ethereal exactly
for variant in "-DETHEREAL_RAY_ATTACKS=1" ""; do
    echo "== engine options: ${variant:-none}"
    if ! clang -std=gnu11 -O2 -Wall -Wno-unused-function $variant -o "$OUT/ethereal_test" \
            tests/c/ethereal_test.c c/ethereal_api.c c/engine_task.c c/ethereal/*.c -lm; then
        echo "BUILD FAILED"
        exit 1
    fi
    "$OUT/ethereal_test" || status=1
done
exit $status
