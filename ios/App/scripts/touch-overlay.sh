#!/bin/bash
# The any-build Touch overlay, bar-touch.sdz (docs/mobile-game.md, Touch overlay for any
# BAR build), for the app bundle. game/build-archive --any-build packs this tree's
# widgets/ and game/overrides/; it needs the index of BAR's rapid package for
# game/mobile.conf's BAR_VERSION (about 0.5 MB), fetched once from BAR's public
# repository into BAR_CACHE. Run by the Xcode build (project.yml).
#   touch-overlay.sh OUT_DIR
set -eu
OUT=${1:?usage: touch-overlay.sh OUT_DIR}
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
CACHE=${BAR_CACHE:-$HOME/Library/Caches/bar-ios}
BAR=$(sed -n 's/^BAR_VERSION=//p' "$ROOT/game/mobile.conf")
python3 -I "$HERE/rapid.py" "$CACHE" byar "Beyond All Reason $BAR" > /dev/null \
  || { echo "error: could not fetch the index of Beyond All Reason $BAR from BAR's rapid repository, needed for the touch overlay"; exit 1; }
mkdir -p "$OUT"
python3 -I "$ROOT/game/build-archive" --any-build --data "$CACHE" --out "$OUT"
