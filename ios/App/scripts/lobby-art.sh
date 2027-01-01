#!/bin/bash
# BAR's lobby art and app icon for the app (docs/lobby.md). The art is BAR's and
# Chobby's and is never committed. This fetches Chobby's package from BAR's public rapid
# repository and BAR's icon from BAR's bar-lobby repository on GitHub, into BAR_CACHE.
# lobby-assets.py makes Resources/Lobby from them, and BAR's icon, scaled to 1024 px,
# becomes the app icon (BAR_APP_ICON in local.conf replaces it at build time). It does
# nothing when every art file sources.tsv lists and the icon are there. Needs python3
# with Pillow, or uv.
# With BAR_ART_AT_RUNTIME=1 (local.conf) the build carries none of BAR's art: this
# removes it from Resources and writes Resources/Lobby/art-manifest.tsv instead
# (art-manifest.py), from which the app fetches and makes the art on first launch
# (docs/lobby.md). That needs only BAR's small package index, not the art.
#   lobby-art.sh         fetch and make the art when any is missing
#   lobby-art.sh --check   only say whether it is there (the Xcode build runs this)
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
LOBBY=$(cd "$HERE/../Resources/Lobby" && pwd)
APPICON=$(cd "$HERE/../Resources/Assets.xcassets/AppIcon.appiconset" && pwd)/icon-1024.png
CACHE=${BAR_CACHE:-$HOME/Library/Caches/bar-ios}
# The Chobby build the art comes from, and bar-lobby's icon at a fixed commit.
CHOBBY="BYAR Chobby test-4682-7a95dbc"
ICON_URL=https://raw.githubusercontent.com/beyond-all-reason/bar-lobby/30f7c5e/buildResources/icon.png
ICON_SHA256=b547e0e67404f2e40941ceaeae4f25c8acf5e56da90b00b39f3f0debd74f2bc6

# The first art file sources.tsv lists that is not there (fonts and tips are committed),
# or the app icon.
missing() {
  while IFS=$'\t' read -r path _; do
    case $path in '#'*|fonts/*|text/*|'') continue ;; esac
    [ -s "$LOBBY/$path" ] || { echo "$path"; return; }
  done < "$LOBBY/sources.tsv"
  [ -s "$APPICON" ] || echo "the app icon"
}

MANIFEST=$LOBBY/art-manifest.tsv
PIN="# lobby art manifest: $CHOBBY, bar-lobby icon $ICON_SHA256"

# Every art file sources.tsv lists, and BAR's icon, that is in Resources.
present() {
  while IFS=$'\t' read -r path _; do
    case $path in '#'*|fonts/*|text/*|'') continue ;; esac
    [ ! -e "$LOBBY/$path" ] || echo "$LOBBY/$path"
  done < "$LOBBY/sources.tsv"
  [ ! -e "$APPICON" ] || echo "$APPICON"
}

if [ "${BAR_ART_AT_RUNTIME:-}" = 1 ]; then
  if [ "${1:-}" = --check ]; then
    left=$(present | head -1)
    [ -z "$left" ] || { echo "error: BAR_ART_AT_RUNTIME build, but BAR's art is in ios/App/Resources ($left). Run ios/App/scripts/lobby-art.sh, which removes it."; exit 1; }
    [ "$(head -1 "$MANIFEST" 2>/dev/null)" = "$PIN" ] || { echo "error: no art manifest for $CHOBBY in ios/App/Resources/Lobby. Run ios/App/scripts/lobby-art.sh."; exit 1; }
    exit 0
  fi
  present | while IFS= read -r f; do rm -f "$f"; done
  find "$LOBBY" -mindepth 1 -type d -empty -delete
  [ "$(head -1 "$MANIFEST" 2>/dev/null)" = "$PIN" ] && exit 0
  echo "[lobby-art] art at run time: the art manifest from BAR's package index"
  TMP=$(mktemp -d)
  trap 'rm -rf "$TMP"' EXIT
  python3 -I "$HERE/rapid.py" "$CACHE" byar-chobby "$CHOBBY" --list > "$TMP/list"
  python3 -I "$HERE/lobby-assets.py" --plan > "$TMP/plan"
  python3 -I "$HERE/art-manifest.py" "$TMP/list" "$TMP/plan" "$MANIFEST.part" "$PIN" "$ICON_URL" "$ICON_SHA256"
  mv "$MANIFEST.part" "$MANIFEST"
  exit 0
fi
# A build with the art bundles no manifest.
rm -f "$MANIFEST"

first=$(missing)
[ -z "$first" ] && exit 0
if [ "${1:-}" = --check ]; then
  echo "error: BAR's lobby art or app icon is not in ios/App/Resources ($first is missing). Run ios/App/scripts/lobby-art.sh, which fetches them from BAR's public archives."
  exit 1
fi

echo "[lobby-art] fetching the lobby art from BAR's archives ($first is missing)"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
python3 -I "$HERE/rapid.py" "$CACHE" byar-chobby "$CHOBBY" \
  '^luamenu/(images/[^/]*\.png$|images/ranks/|images/skirmish/(gametype|difficulty)/|configs/gameconfig/byar/(sidepics/|skinning/(logo|headinglarge)\.png$|skinning/loadpictures/bar4k_loadingscreen_[0-9]+\.jpg$)|widgets/chili/skins/armada blues/)' \
  "$TMP/src" > /dev/null
icon=$CACHE/bar-lobby-icon-$ICON_SHA256.png
if [ ! -s "$icon" ]; then
  mkdir -p "$CACHE"
  curl -sfL -o "$icon.part" "$ICON_URL"
  [ "$(shasum -a 256 "$icon.part" | cut -d' ' -f1)" = "$ICON_SHA256" ] \
    || { rm -f "$icon.part"; echo "error: BAR's icon from $ICON_URL does not match its hash"; exit 1; }
  mv "$icon.part" "$icon"
fi
mkdir -p "$TMP/src/bar-lobby/buildResources"
cp "$icon" "$TMP/src/bar-lobby/buildResources/icon.png"
if python3 -c 'import PIL' 2> /dev/null; then PY=(python3); else PY=(uv run --quiet --no-project --with pillow python); fi
"${PY[@]}" -I "$HERE/lobby-assets.py" "$TMP/src" "$LOBBY" --art
# BAR's 512 px icon is opaque; the asset catalog takes one 1024 px image.
"${PY[@]}" -I -c 'import sys; from PIL import Image
Image.open(sys.argv[1]).convert("RGB").resize((1024, 1024), Image.LANCZOS).save(sys.argv[2])' "$icon" "$APPICON"
first=$(missing)
[ -z "$first" ] || { echo "error: the lobby art fetch did not make $first"; exit 1; }
