#!/bin/bash
# Builds a git release of the game for the Playdate: Chess.pdx with its own
# bundle ID (com.trent.chess.git), so it installs next to the Catalog and
# itch.io versions instead of over them, and keeps its own saves.
#
#   tools/build_release.sh <version> [output-dir]
#
# <version> is X.Y.Z; it becomes pdxinfo's version, and buildNumber is
# X*10000 + Y*100 + Z so every release installs over the previous one.
# Writes <output-dir>/Chess.pdx and <output-dir>/Chess-vX.Y.Z.pdx.zip
# (default output-dir: build/release). Device only: to play in the
# Simulator, build from source with `make`.
#
# Runs on macOS and Linux (the release workflow uses Linux).
set -euo pipefail
cd "$(dirname "$0")/.."
REPO=$(pwd)

VERSION=${1:-}
OUT=${2:-$REPO/build/release}
BUNDLE_ID=com.trent.chess.git

if ! [[ $VERSION =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
    echo "usage: tools/build_release.sh X.Y.Z [output-dir]" >&2
    exit 1
fi
MAJOR=${BASH_REMATCH[1]}; MINOR=$((10#${BASH_REMATCH[2]})); PATCH=$((10#${BASH_REMATCH[3]}))
if [ "$MINOR" -ge 100 ] || [ "$PATCH" -ge 100 ]; then
    echo "minor and patch must be below 100 (buildNumber is X*10000 + Y*100 + Z)" >&2
    exit 1
fi
BUILD_NUMBER=$((MAJOR * 10000 + MINOR * 100 + PATCH))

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

# the Lua game, with the release's pdxinfo
cp -R src "$WORK/src"
rm -f "$WORK/src"/pdex.*
sed -e "s/^bundleID=.*/bundleID=$BUNDLE_ID/" \
    -e "s/^version=.*/version=$VERSION/" \
    -e "s/^buildNumber=.*/buildNumber=$BUILD_NUMBER/" \
    src/pdxinfo > "$WORK/src/pdxinfo"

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

echo "built $OUT/Chess-v$VERSION.pdx.zip ($BUNDLE_ID, version $VERSION, build $BUILD_NUMBER)"
