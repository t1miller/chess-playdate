#!/bin/bash
# Records the README's GIF: plays the scripted tour in tests/showcase in the
# Simulator (through tests/run_sim_tests.sh), then turns its timed frames
# into a GIF at twice the Playdate's size.
#
#   tools/make_showcase.sh [output.gif]      (default docs/media/showcase.gif)
#
# Needs ffmpeg (brew install ffmpeg). SCALE=1 keeps the Playdate's 400x240.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=${1:-docs/media/showcase.gif}
SCALE=${SCALE:-2}

command -v ffmpeg > /dev/null || { echo "ffmpeg not found (brew install ffmpeg)" >&2; exit 1; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/chess-showcase.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

echo "recording the tour in the Simulator (about 3 minutes)..."
if ! SIM_TEST_BUNDLE_ID=com.trent.chess.simtest.showcase \
        SIM_TEST_MAIN=tests/showcase/showcase_main.lua SIM_TEST_TIMEOUT=600 \
        tests/run_sim_tests.sh "$WORK/frames" > "$WORK/run.log" 2>&1; then
    grep -v '^  f_' "$WORK/run.log"
    exit 1
fi

# frames are f_<ms since the start>.png; each lasts until the next one, and
# runs of identical frames become one longer frame
python3 - "$WORK/frames" "$WORK/frames.txt" <<'EOF'
import hashlib, os, sys
frames_dir, list_path = sys.argv[1], sys.argv[2]
frames = sorted(f for f in os.listdir(frames_dir) if f.startswith("f_") and f.endswith(".png"))
times = [int(f[2:-4]) for f in frames]
kept = []   # (file, start ms)
last_hash = None
for f, t in zip(frames, times):
    h = hashlib.md5(open(os.path.join(frames_dir, f), "rb").read()).hexdigest()
    if h != last_hash:
        kept.append((f, t))
        last_hash = h
end = times[-1] + 50
with open(list_path, "w") as out:
    for i, (f, t) in enumerate(kept):
        nxt = kept[i + 1][1] if i + 1 < len(kept) else end
        out.write(f"file '{os.path.join(frames_dir, f)}'\nduration {(nxt - t) / 1000:.3f}\n")
    out.write(f"file '{os.path.join(frames_dir, kept[-1][0])}'\n")
print(f"{len(frames)} frames, {len(kept)} different, {end / 1000:.0f} s")
EOF

mkdir -p "$(dirname "$OUT")"
ffmpeg -v error -y -f concat -safe 0 -i "$WORK/frames.txt" -fps_mode vfr \
    -vf "scale=iw*$SCALE:ih*$SCALE:flags=neighbor,split[a][b];[a]palettegen=max_colors=2:reserve_transparent=0[p];[b][p]paletteuse=dither=none" \
    -loop 0 "$OUT"
echo "wrote $OUT ($(du -h "$OUT" | cut -f1))"
