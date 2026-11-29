#!/bin/bash
# Run the simulator build in the iOS Simulator on mac-host.
#   sim.sh install [Dev|Release]      install the built app on the device
#   sim.sh seed [CONTENT_DIR]         copy content into the app's data container
#                                     (default ~/build/bar/content-test), as an APFS
#                                     clone, so no 2 GB download and almost no disk
#   sim.sh launch [ARGS...]           launch, e.g. -BarHost 203.0.113.161 -BarPort 18453
#                                     -BarName armjoin -BarAutoJoin YES
#   sim.sh container                  print the data container path
#   sim.sh stop
# SIM_DEVICE names the simulator (default bar-headless, made as in development.md).
set -eu
DEV=${SIM_DEVICE:-bar-headless}
IOS=$HOME/build/bar/ios
ID() { /usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$1/Info.plist"; }
boot() { xcrun simctl bootstatus "$DEV" -b > /dev/null; }
case ${1:-} in
  install)
    APP=$IOS/app-build/Build/Products/${2:-Dev}-iphonesimulator/Bar.app
    boot; xcrun simctl install "$DEV" "$APP"; echo "installed $(ID "$APP")" ;;
  seed)
    SRC=${2:-$HOME/build/bar/content-test}
    C=$(xcrun simctl get_app_container "$DEV" "${BUNDLE:-com.example.bar.dev}" data)
    D="$C/Library/Application Support/bar/content"
    mkdir -p "$(dirname "$D")"; rm -rf "$D"
    cp -Rpc "$SRC" "$D"   # -c: clonefile, shares blocks with the source
    echo "seeded $D from $SRC" ;;
  launch)
    shift; boot
    xcrun simctl terminate "$DEV" "${BUNDLE:-com.example.bar.dev}" 2>/dev/null || true
    # SIM_STDERR: file for the app's stderr (the display glue logs there).
    xcrun simctl launch ${SIM_STDERR:+--stderr="$SIM_STDERR"} "$DEV" "${BUNDLE:-com.example.bar.dev}" "$@" ;;
  container) xcrun simctl get_app_container "$DEV" "${BUNDLE:-com.example.bar.dev}" data ;;
  stop) xcrun simctl terminate "$DEV" "${BUNDLE:-com.example.bar.dev}" ;;
  *) sed -n 2,13p "$0"; exit 2 ;;
esac
