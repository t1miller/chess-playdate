#!/bin/bash
# Checks that the Playdate and this Mac pick the same moves: replays every
# engine search in a botlog.txt (written while the Playdate plays Lichess as
# a bot, see tests/rating/LICHESS.md) with the engine built here.
#
#   tests/rating/verify_device.sh [botlog.txt] [-v]
#
# Without a path it reads the Simulator's log. For the device's, mount it
# (Settings > System > Reboot to Data Disk, or `pdutil <port> datadisk`) and
# pass /Volumes/PLAYDATE/Data/<bundle id>/botlog.txt.
set -u
cd "$(dirname "$0")/../.." || exit 1

BUNDLE=$(sed -n 's/^bundleID=//p' src/pdxinfo)
LOG=${1:-$HOME/Developer/PlaydateSDK/Disk/Data/$BUNDLE/botlog.txt}
shift 2>/dev/null
[ -f "$LOG" ] || { echo "no log at $LOG" >&2; exit 2; }

mkdir -p build/rating
BIN=build/rating/verify_device
# the same sources and options as the rating engine (run_rating.sh)
clang -std=gnu11 -O2 -w -DNDEBUG -DETHEREAL_RAY_ATTACKS=1 -Ic -o "$BIN" \
    tests/rating/verify_device.c c/ethereal_api.c c/engine_task.c c/ethereal/*.c -lm || exit 1
"$BIN" "$LOG" "$@"
