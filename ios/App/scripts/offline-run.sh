#!/bin/bash
# Offline skirmish in the Simulator (docs/offline.md): the app hosts the game itself
# and runs BARb, no host anywhere. On mac-host, inside a sim-game lease:
#   $BAR_WRAP sim-game -- offline-run.sh NAME SECONDS [APP ARGS...]
# Installs the build, seeds CONTENT (a synced content dir) when set, copies the probe
# widget (widgets/tests/offline_probe.lua, PROBE=path) into the write dir, launches with
# -BarSkirmish YES plus APP ARGS, takes a screenshot every SHOT_EVERY s (default 120),
# then pulls app.log, infolog.txt and the start script into
# ~/build/bar/ios/offline/runs/NAME/ and stops the app.
# SIM_DEVICE (default bar-offline) and APP_OUT as for sim.sh.
set -eu
NAME=${1:?usage: offline-run.sh NAME SECONDS [APP ARGS...]} SECS=${2:?seconds}; shift 2
export SIM_DEVICE=${SIM_DEVICE:-bar-offline}
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=$HOME/build/bar/ios/offline/runs/$NAME
[ -e "$OUT" ] && { echo "run $NAME exists" >&2; exit 2; }
mkdir -p "$OUT"
"$HERE/sim.sh" install
[ -n "${CONTENT:-}" ] && "$HERE/sim.sh" seed "$CONTENT"
W="$("$HERE/sim.sh" container)/Library/Application Support/bar"
mkdir -p "$W/LuaUI/Widgets"
cp "${PROBE:-$HERE/../../../widgets/tests/offline_probe.lua}" "$W/LuaUI/Widgets/offline_probe.lua"
: > "$W/app.log"
SIM_STDERR=$OUT/stderr.txt "$HERE/sim.sh" launch -BarAutoJoin YES -BarAskNotifications NO \
  -BarName offline -BarNameConfirmed YES -BarSkirmish YES "$@" > "$OUT/launch.txt"
start=$(date +%s) next=0
while :; do
  t=$(( $(date +%s) - start ))
  [ $t -ge "$SECS" ] && break
  if [ $t -ge $next ]; then
    xcrun simctl io "$SIM_DEVICE" screenshot "$OUT/shot-$(printf %04d $t).png" > /dev/null 2>&1 || true
    next=$(( next + ${SHOT_EVERY:-120} ))
  fi
  grep -a "\[offline\]" "$W/infolog.txt" 2>/dev/null | tail -1 > "$OUT/last.txt" || true
  if grep -q "engine exit" "$W/app.log" 2>/dev/null; then echo "engine exited at $t s"; break; fi
  sleep 5
done
cp "$W/app.log" "$W/infolog.txt" "$W/skirmish.txt" "$OUT/" 2>/dev/null || true
"$HERE/sim.sh" stop 2>/dev/null || true
echo "[offline-run] $NAME: $(grep -ac '\[offline\] frame' "$OUT/infolog.txt" 2>/dev/null) probe lines"
grep -a "\[offline\]" "$OUT/infolog.txt" | tail -3 || true
grep -a "footprint\|memory" "$OUT/app.log" | tail -3 || true
