#!/bin/bash
# Build the app on this Mac from the checkout this script is in (the Makefile runs it
# here, or on BAR_MAC from a copy of ios/App, ios/BarContent and config/phone).
# Settings from local.conf (conf.sh).
#   [ENGINE=gfx|headless] [ETAG=-name] [UNSIGNED=1] [DRY_RUN=1] build.sh [sim|device|ipa]
# ENGINE=gfx (the default) links the graphical engine with Mesa and MoltenVK;
# headless links spring-headless (spectating and sync tests, nothing drawn).
# ETAG=-name links the graphical engine from a tree of one's own (engine.sh).
# sim (the default) builds for the iOS Simulator, signed ad hoc.
# device builds for an iPhone with Xcode's automatic signing for BAR_TEAM_ID, then
# installs on BAR_TEST_DEVICE when that is set. It needs the iPhone engine build and
# an Apple account of that team signed in to Xcode on this Mac. Automatic signing
# registers the bundle id and turns on the capabilities the entitlements ask for (the
# increased memory limit and extended virtual addressing), which the game needs.
# UNSIGNED=1 builds for the iPhone without signing (a compile and link check) and
# installs nothing. DRY_RUN=1 prints the xcodebuild command and stops.
# ipa builds a prebuilt app to share (docs/building.md, Sideloading): an UNSIGNED=1
# iPhone build with BAR_ART_AT_RUNTIME=1, the project's own icon, bundle id IPA_BUNDLE_ID
# (default com.example.bar) and none of local.conf's servers, team or icon, signed ad
# hoc with its entitlements and zipped as APP_OUT/Bar.ipa for a tool that re-signs it.
set -eu
CONFIG=Release   # the one variant (project.yml)
PLAT=${1:-sim}
export PATH=/opt/homebrew/bin:$PATH
HERE=$(cd "$(dirname "$0")" && pwd)
IPA=
if [ "$PLAT" = ipa ]; then
  # Set before conf.sh, so local.conf's values do not apply (the environment wins).
  export BAR_ART_AT_RUNTIME=1 BAR_BUNDLE_ID=${IPA_BUNDLE_ID:-com.example.bar} BAR_APP_ICON= BAR_TEAM_ID= \
    BAR_LOBBY_HOST= BAR_LOBBY_PORT= BAR_CONTENT_URL= BAR_PUSH_URL= BAR_GAME_HOST= BAR_TEST_DEVICE=
  IPA=1 UNSIGNED=1 PLAT=device
fi
. "$HERE/conf.sh"
IOS=$BAR_BUILD_ROOT/ios
# APP_SRC and APP_OUT let parallel work build its own copy without touching another's.
SRC=${APP_SRC:+$APP_SRC/ios/App}
SRC=${SRC:-$(dirname "$HERE")}
OUT=${APP_OUT:-$IOS/app-build}
case $OUT in /*) ;; *) OUT=$PWD/$OUT ;; esac   # a relative APP_OUT is from here, not $SRC
ENGINE=${ENGINE:-gfx}
case $PLAT in
  sim) SDK=iphonesimulator DEST='generic/platform=iOS Simulator' SIM_ONLY=1
       SIGN=(CODE_SIGNING_ALLOWED=YES) ;;
  device) SDK=iphoneos DEST='generic/platform=iOS' SIM_ONLY=
       if [ "${UNSIGNED:-}" = 1 ]; then
         SIGN=(CODE_SIGNING_ALLOWED=NO)
       else
         [ -n "${BAR_TEAM_ID:-}" ] || {
           echo "build.sh device: BAR_TEAM_ID is empty. Set it in local.conf to the Apple team that signs the app (Xcode, Settings, Accounts), or use UNSIGNED=1 for a build that is not signed." >&2
           exit 2; }
         SIGN=(-allowProvisioningUpdates CODE_SIGN_STYLE=Automatic DEVELOPMENT_TEAM="$BAR_TEAM_ID"
               CODE_SIGN_IDENTITY="Apple Development" CODE_SIGNING_ALLOWED=YES)
       fi ;;
  *) echo "usage: build.sh [sim|device|ipa]" >&2; exit 2 ;;
esac
LOG=$OUT-$CONFIG-$PLAT.log

# Build stamp: the time and the source commit (.source-commit, written by `make push`),
# in the Info.plist as BarBuildStamp and CFBundleVersion (CURRENT_PROJECT_VERSION). The app logs it at launch.
NUM=$(date +%Y%m%d.%H%M%S)
STAMP="$NUM $(cat "$SRC/.source-commit" 2>/dev/null || echo nocommit) $ENGINE"
BUILD=(xcodebuild -project Bar.xcodeproj -scheme Bar -configuration "$CONFIG"
  -sdk $SDK -destination "$DEST" -derivedDataPath "$OUT"
  CURRENT_PROJECT_VERSION="$NUM" BAR_BUILD_STAMP="$STAMP" "${SIGN[@]}" build)
if [ "${DRY_RUN:-}" = 1 ]; then
  echo "[app] would run in $SRC:"; printf ' %q' "${BUILD[@]}"; echo
  exit 0
fi

# Engine objects, link arguments and the generated xcconfig.
BAR_SIM_ONLY=$SIM_ONLY ENGINE=$ENGINE ETAG=${ETAG:-} "$HERE/engine-config.sh" "$SRC"
if [ $PLAT = device ] && ! grep -q 'BAR_ENGINE_LDFLAGS\[sdk=iphoneos' "$SRC/Config/Engine.generated.xcconfig"; then
  echo "build.sh device: no iPhone engine build in $IOS (engine.sh and engine-lib.sh for the iPhone)" >&2
  exit 1
fi
# BAR's lobby art, fetched from BAR's archives when missing (it is never committed).
"$HERE/lobby-art.sh"
echo "[app] build $STAMP"

# Bundle id, team and servers from local.conf, for the Xcode build and the Info.plist.
bar_xcconfig "$SRC/Config/Local.generated.xcconfig"
echo "[app] settings from ${BAR_CONF_FILE:-no local.conf}, bundle $BAR_BUNDLE_ID"

cd "$SRC"
xcodegen generate --quiet --spec project.yml
bar_entitlements Resources/Bar.entitlements
bar_wrap app-build "${BUILD[@]}" > "$LOG" 2>&1 \
  || { grep -E "error:|ld: |Undefined symbols" -A3 "$LOG" | head -80; echo "[app] build failed, log $LOG"; exit 1; }
APP=$OUT/Build/Products/$CONFIG-$SDK/Bar.app
echo "[app] $APP ($(du -sh "$APP" | cut -f1))"

# The prebuilt app: Payload/Bar.app without debug or local symbols (their debug map
# names the build machine's paths), signed ad hoc so a re-signing tool sees the
# entitlements it asks for, zipped.
if [ -n "$IPA" ]; then
  STAGE=$OUT/ipa
  rm -rf "$STAGE" "$OUT/Bar.ipa"
  mkdir -p "$STAGE/Payload"
  ditto "$APP" "$STAGE/Payload/Bar.app"
  xcrun strip -S -x "$STAGE/Payload/Bar.app/Bar" 2> /dev/null
  for f in "$STAGE/Payload/Bar.app/Frameworks/"*.framework; do
    [ -e "$f" ] || continue
    xcrun strip -S -x "$f/$(basename "$f" .framework)" 2> /dev/null
    codesign --force --sign - --timestamp=none "$f" > /dev/null
  done
  codesign --force --sign - --timestamp=none --entitlements "$SRC/Resources/Bar.entitlements" "$STAGE/Payload/Bar.app"
  (cd "$STAGE" && zip -qry "$OUT/Bar.ipa" Payload)
  rm -rf "$STAGE"
  echo "[app] $OUT/Bar.ipa ($(du -sh "$OUT/Bar.ipa" | cut -f1)), bundle $BAR_BUNDLE_ID, unsigned for sideloading"
fi

# A signed iPhone build goes on the test phone when one is named.
if [ $PLAT = device ] && [ "${UNSIGNED:-}" != 1 ] && [ -n "${BAR_TEST_DEVICE:-}" ]; then
  echo "[app] installing on $BAR_TEST_DEVICE"
  xcrun devicectl device install app --device "$BAR_TEST_DEVICE" "$APP"
fi
