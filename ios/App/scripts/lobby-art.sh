#!/bin/bash
# BAR's lobby art for the app (docs/lobby-ui.md, Assets). The art is BAR's and Chobby's
# and is never committed. This fetches Chobby's package from BAR's public rapid
# repository and BAR's icon from BAR's bar-lobby repository on GitHub, into BAR_CACHE,
# and lobby-assets.py makes Resources/Lobby from them. It does nothing when every art
# file sources.tsv lists is there. Needs python3 with Pillow, or uv.
#   lobby-art.sh           fetch and make the art when any is missing
#   lobby-art.sh --check   only say whether it is there (the Xcode build runs this)
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
LOBBY=$(cd "$HERE/../Resources/Lobby" && pwd)
CACHE=${BAR_CACHE:-$HOME/Library/Caches/bar-ios}
# The Chobby build the art comes from, and bar-lobby's icon at a fixed commit.
CHOBBY="BYAR Chobby test-4682-7a95dbc"
ICON_URL=https://raw.githubusercontent.com/beyond-all-reason/bar-lobby/30f7c5e/buildResources/icon.png
ICON_SHA256=b547e0e67404f2e40941ceaeae4f25c8acf5e56da90b00b39f3f0debd74f2bc6

# The first art file sources.tsv lists that is not there (fonts and tips are committed).
missing() {
  while IFS=$'\t' read -r path _; do
    case $path in '#'*|fonts/*|text/*|'') continue ;; esac
    [ -s "$LOBBY/$path" ] || { echo "$path"; return; }
  done < "$LOBBY/sources.tsv"
}

first=$(missing)
[ -z "$first" ] && exit 0
if [ "${1:-}" = --check ]; then
  echo "error: BAR's lobby art is not in ios/App/Resources/Lobby ($first is missing). Run ios/App/scripts/lobby-art.sh, which fetches it from BAR's public archives."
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
first=$(missing)
[ -z "$first" ] || { echo "error: the lobby art fetch did not make $first"; exit 1; }
