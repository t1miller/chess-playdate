#!/bin/bash
# Runs every tests/unit/*_test.lua with plain Lua 5.4 (brew install lua).
# Exits non-zero if any test file fails.
set -u
cd "$(dirname "$0")/.." || exit 1

LUA=$(command -v lua5.4 || command -v lua)
if [ -z "$LUA" ]; then
    echo "lua 5.4 not found (brew install lua)" >&2
    exit 1
fi

failed=0
for test in tests/unit/*_test.lua; do
    printf '%-40s ' "$test"
    if output=$("$LUA" "$test" 2>&1); then
        echo "$output" | tail -1
    else
        failed=1
        echo "FAILED"
        echo "$output" | sed 's/^/    /'
    fi
done

if [ $failed -ne 0 ]; then
    echo "unit tests FAILED"
    exit 1
fi
echo "unit tests passed"
