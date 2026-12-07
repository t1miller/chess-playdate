#!/bin/bash
# Builds the game for the Playdate as released: Chess.pdx exactly as
# src/pdxinfo describes it (the same bundle ID, version and build number on
# GitHub, the Catalog and itch.io), zipped as Chess-vX.Y.Z.pdx.zip.
#
#   tools/build_release.sh [output-dir]
#
# Writes <output-dir>/Chess.pdx and <output-dir>/Chess-v<version>.pdx.zip
# (default output-dir: build/release). Device only: to play in the
# Simulator, build with `make`.
#
# Runs on macOS and Linux (CI and the release workflow use Linux).
set -euo pipefail
cd "$(dirname "$0")/.."
REPO=$(pwd)

OUT=${1:-$REPO/build/release}
VERSION=$(sed -n 's/^version=//p' src/pdxinfo)
[ -n "$VERSION" ] || { echo "no version in src/pdxinfo" >&2; exit 1; }

SDK=${PLAYDATE_SDK_PATH:-}
if [ -z "$SDK" ] && [ -f ~/.Playdate/config ]; then
    SDK=$(grep -E '^\s*SDKRoot' ~/.Playdate/config | head -n 1 | cut -c9-)
fi
if [ -z "$SDK" ] || [ ! -x "$SDK/bin/pdc" ]; then
    echo "Playdate SDK not found; set PLAYDATE_SDK_PATH" >&2
    exit 1
fi
export PLAYDATE_SDK_PATH=$SDK

WORK=$(mktemp -d "${TMPDIR:-/tmp}/chess-release.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

# the Lua game, without any Simulator library left in src/ by `make`
cp -R src "$WORK/src"
rm -f "$WORK/src"/pdex.*

# the C engine for the device (-B: never reuse objects from another build)
if ! make -s -B device_bin > "$WORK/make.log" 2>&1; then
    echo "C BUILD FAILED"
    cat "$WORK/make.log"
    exit 1
fi
cp build/pdex.elf "$WORK/src/"

mkdir -p "$OUT"
rm -rf "$OUT/Chess.pdx" "$OUT/Chess-v$VERSION.pdx.zip"
PDCFLAGS=()
[ "$(uname -s)" = Linux ] && PDCFLAGS=(-sdkpath "$SDK")
if ! "$SDK/bin/pdc" ${PDCFLAGS[@]+"${PDCFLAGS[@]}"} "$WORK/src" "$OUT/Chess.pdx" > "$WORK/pdc.log" 2>&1; then
    echo "PDC FAILED"
    cat "$WORK/pdc.log"
    exit 1
fi
(cd "$OUT" && zip -qr "Chess-v$VERSION.pdx.zip" Chess.pdx)

echo "built $OUT/Chess-v$VERSION.pdx.zip (version $VERSION, build $(sed -n 's/^buildNumber=//p' src/pdxinfo))"
