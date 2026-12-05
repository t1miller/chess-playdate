#!/bin/bash
# Builds the Ethereal engine (c/) for the desktop and runs tests/c.
set -u
cd "$(dirname "$0")/.." || exit 1

OUT=$(mktemp -d "${TMPDIR:-/tmp}/chess-ctest.XXXXXX")
if ! clang -std=gnu11 -O2 -Wall -Wno-unused-function -o "$OUT/ethereal_test" \
        tests/c/ethereal_test.c c/ethereal_api.c c/engine_task.c c/ethereal/*.c -lm; then
    echo "BUILD FAILED"
    exit 1
fi
"$OUT/ethereal_test"
