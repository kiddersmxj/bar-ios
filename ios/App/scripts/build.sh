#!/bin/bash
# Build the app on mac-host from ~/build/bar/ios/app-src (a copy of this repo's
# ios/App, ios/BarContent and config/phone; the Makefile puts it there).
#   [ENGINE=gfx|headless] [ETAG=-name] build.sh [sim]
# ENGINE=gfx (the default) links the graphical engine with Mesa and MoltenVK;
# headless links spring-headless (spectating and sync tests, nothing drawn).
# ETAG=-name links the graphical engine from a tree of one's own (engine.sh).
# Builds for the iOS Simulator only, signed ad hoc. iPhone builds go through
# a separate release step (docs/ios-app.md).
set -eu
CONFIG=Release   # the one variant (project.yml)
PLAT=${1:-sim}
export PATH=/opt/homebrew/bin:$PATH
IOS=$HOME/build/bar/ios
# APP_SRC and APP_OUT let parallel work build its own copy without touching another's.
SRC=${APP_SRC:-$IOS/app-src}/ios/App
OUT=${APP_OUT:-$IOS/app-build}
HERE=$(cd "$(dirname "$0")" && pwd)
ENGINE=${ENGINE:-gfx}
case $PLAT in sim) SDK=iphonesimulator DEST='generic/platform=iOS Simulator' ;;
              *) echo "only sim; iPhone builds go through the release build" >&2; exit 2 ;; esac
lease() { $BAR_WRAP app-build -- "$@"; }

# Engine objects, link arguments and the generated xcconfig.
BAR_SIM_ONLY=1 ENGINE=$ENGINE ETAG=${ETAG:-} "$HERE/engine-config.sh" "$SRC"
# BAR's lobby art, fetched from BAR's archives when missing (it is never committed).
"$HERE/lobby-art.sh"

# Build stamp: the time and the source commit (.source-commit, written by `make push`),
# in the Info.plist as BarBuildStamp and CFBundleVersion (CURRENT_PROJECT_VERSION). The app logs it at launch.
NUM=$(date +%Y%m%d.%H%M%S)
STAMP="$NUM $(cat "$SRC/.source-commit" 2>/dev/null || echo nocommit) $ENGINE"
echo "[app] build $STAMP"

cd "$SRC"
xcodegen generate --quiet --spec project.yml
lease xcodebuild -project Bar.xcodeproj -scheme Bar -configuration "$CONFIG" \
  -sdk $SDK -destination "$DEST" -derivedDataPath "$OUT" \
  CURRENT_PROJECT_VERSION="$NUM" BAR_BUILD_STAMP="$STAMP" \
  CODE_SIGNING_ALLOWED=YES build > "$OUT-$CONFIG-$PLAT.log" 2>&1 \
  || { grep -E "error:|ld: |Undefined symbols" -A3 "$OUT-$CONFIG-$PLAT.log" | head -80; echo "[app] build failed, log $OUT-$CONFIG-$PLAT.log"; exit 1; }
APP=$OUT/Build/Products/$CONFIG-$SDK/Bar.app
echo "[app] $APP ($(du -sh "$APP" | cut -f1))"
