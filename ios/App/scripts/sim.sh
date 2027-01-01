#!/bin/bash
# Run the simulator build in the iOS Simulator on this Mac.
#   sim.sh install                    install the built app on the device
#   sim.sh seed [CONTENT_DIR]         copy content into the app's data container
#                                     (default $BAR_BUILD_ROOT/content-test), as an APFS
#                                     clone, so no 2 GB download and almost no disk
#   sim.sh launch [ARGS...]           launch (silent; SOUND=1 for sound), e.g. -BarHost 192.0.2.10 -BarPort 18453
#                                     -BarName tester -BarAutoJoin YES
#   sim.sh container                  print the data container path
#   sim.sh stop
# SIM_DEVICE names the simulator (default bar-headless, made as in docs/building.md);
# APP_OUT the build output build.sh used (default $BAR_BUILD_ROOT/ios/app-build);
# BUNDLE the app (default BAR_BUNDLE_ID).
set -eu
DEV=${SIM_DEVICE:-bar-headless}
. "$(dirname "$0")/conf.sh"
IOS=$BAR_BUILD_ROOT/ios
BUNDLE=${BUNDLE:-$BAR_BUNDLE_ID}
ID() { /usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$1/Info.plist"; }
boot() { xcrun simctl bootstatus "$DEV" -b > /dev/null; }
case ${1:-} in
  install)
    APP=${APP_OUT:-$IOS/app-build}/Build/Products/Release-iphonesimulator/Bar.app
    boot; xcrun simctl install "$DEV" "$APP"; echo "installed $(ID "$APP")" ;;
  seed)
    SRC=${2:-$BAR_BUILD_ROOT/content-test}
    C=$(xcrun simctl get_app_container "$DEV" "$BUNDLE" data)
    D="$C/Library/Application Support/bar/content"
    mkdir -p "$(dirname "$D")"; rm -rf "$D"
    cp -Rpc "$SRC" "$D"   # -c: clonefile, shares blocks with the source
    echo "seeded $D from $SRC" ;;
  launch)
    shift; boot
    xcrun simctl terminate "$DEV" "$BUNDLE" 2>/dev/null || true
    # SIM_STDERR: file for the app's stderr (the display glue logs there).
    # Silent unless SOUND=1 (SimAudio.swift): the Mac's own speakers.
    [ "${SOUND:-}" = 1 ] && export SIMCTL_CHILD_SOUND=1
    xcrun simctl launch ${SIM_STDERR:+--stderr="$SIM_STDERR"} "$DEV" "$BUNDLE" "$@" ;;
  container) xcrun simctl get_app_container "$DEV" "$BUNDLE" data ;;
  stop) xcrun simctl terminate "$DEV" "$BUNDLE" ;;
  *) sed -n 2,14p "$0"; exit 2 ;;
esac
