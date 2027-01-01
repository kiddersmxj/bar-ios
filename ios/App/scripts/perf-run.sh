#!/bin/bash
# Performance run: the app plays a fixed scene with a fixed camera path at real speed,
# perf_bench.lua logs render figures once a second, and perf-report.py prints the
# verdict. Runs on the build Mac (docs/building.md).
#   DEVICE=<udid> perf-run.sh NAME    on a phone (paired, unlocked)
#   SIM=<device>  perf-run.sh NAME    in the iOS Simulator (plumbing only)
# Needs, in $ASSETS (default $PERF_DIR/assets, put there by `make perf`):
# perf_bench.lua and the reference demo (DEMO, default redcomet-mobile-barb-mobile012.sdfz).
#   MODE     demo (default): the phone replays the demo itself and skips to each
#            segment (app with -BarDemo, commit fd8ac46). live: joins a BARb game
#            on the test host at 1x (PORT, default 18496) and waits for each segment
#   live mode needs testhost.sh (where the host runs) next to this script
#   PLAN     plan file to use instead of the default for MODE
#   DEMO     demo file in $ASSETS (default the BAR Mobile 0.12 reference demo). A demo
#            replays only with its exact game archive in the app's content
#   OVERVIEW, BASE, FIGHT  demo frames of the three segments (defaults fit DEMO)
#   SEGS     seconds measured per segment, "overview base fight" (default "60 60 90")
#   MVKPERF  1 (default): MoltenVK performance tracking, GPU time per frame in the report
#   HUD      1: Metal performance HUD on screen (shows in the screenshots)
#   APPENV   more environment for the app, JSON members without braces
#            ('"mesa_glthread":"false","MVK_CONFIG_USE_METAL_ARGUMENT_BUFFERS":"0"')
#   TIMEOUT  wall clock limit in seconds (default 1500)
#   LOBBY_ARGS  lobby for the app, plain words (default -BarLocalLobby YES)
#   BUNDLE   the app (default BAR_BUNDLE_ID); PERF_DIR where runs go
#            (default BAR_BUILD_ROOT/ios/perf; settings from local.conf, scripts/conf.sh)
set -u
NAME=${1:?usage: perf-run.sh NAME}
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/conf.sh"
BUNDLE=${BUNDLE:-$BAR_BUNDLE_ID}
PERF_DIR=${PERF_DIR:-$BAR_BUILD_ROOT/ios/perf}
case $PERF_DIR in /*) ;; *) PERF_DIR=$HOME/$PERF_DIR ;; esac
MODE=${MODE:-demo} MVKPERF=${MVKPERF:-1} HUD=${HUD:-0} TIMEOUT=${TIMEOUT:-1500}
ASSETS=${ASSETS:-$PERF_DIR/assets}
OUT=$PERF_DIR/$NAME
PORT=${PORT:-18496}
if [ "$MODE" = live ]; then
  [ -f "$HERE/testhost.sh" ] || { echo "MODE=live needs your own test host script, testhost.sh, next to this script" >&2; exit 2; }
  . "$HERE/testhost.sh"
fi
W="Library/Application Support/bar"
DEMO=${DEMO:-redcomet-mobile-barb-mobile012.sdfz}
[ -e "$OUT" ] && { echo "$OUT exists; pick another NAME" >&2; exit 2; }
mkdir -p "$OUT"
for f in perf_bench.lua $DEMO; do
  [ -f "$ASSETS/$f" ] || { echo "missing $ASSETS/$f (run make perf from ios/App in your checkout)" >&2; exit 2; }
done

# Scene. Demo frames: the 0.12 reference game (Red Comet Remake 1.8 Mobile) ends at
# frame 67034 (37 min); the defaults put the fight near its end. The 0.9 demo
# (redcomet-barb-mobile09.sdfz) ends at 74578: OVERVIEW=18000 BASE=36000 FIGHT=66000.
# Segments must be in frame order.
read -r S1 S2 S3 <<< "${SEGS:-60 60 90}"
if [ -n "${PLAN:-}" ]; then cp "$PLAN" "$OUT/plan.txt"
elif [ "$MODE" = demo ]; then
  printf '%s\n' enabled=1 run=$NAME mode=demo settle=10 \
    seg=overview,${OVERVIEW:-15000},$S1,overview seg=base,${BASE:-30000},$S2,base seg=fight,${FIGHT:-60000},$S3,fight quit=1 > "$OUT/plan.txt"
else
  printf '%s\n' enabled=1 run=$NAME mode=live settle=10 \
    seg=overview,900,$S1,overview seg=base,3600,$S2,base seg=fight,9000,$S3,fight quit=1 > "$OUT/plan.txt"
fi
printf 'enabled=0\n' > "$OUT/plan-off.txt"; : > "$OUT/empty"

ENVJSON="{\"MVK_CONFIG_LOG_LEVEL\":\"$([ "$MVKPERF" = 1 ] && echo 3 || echo 1)\""
[ "$MVKPERF" = 1 ] && ENVJSON="$ENVJSON,\"MVK_CONFIG_PERFORMANCE_TRACKING\":\"1\",\"MVK_CONFIG_PERFORMANCE_LOGGING_FRAME_COUNT\":\"120\""
[ "$HUD" = 1 ] && ENVJSON="$ENVJSON,\"MTL_HUD_ENABLED\":\"1\""
[ -n "${APPENV:-}" ] && ENVJSON="$ENVJSON,$APPENV"
ENVJSON="$ENVJSON}"
# Auto join needs a valid name even for a demo.
ARGS=(-BarAutoJoin YES -BarAskNotifications NO -BarName armjoin)
read -ra LOBBYARG <<< "${LOBBY_ARGS--BarLocalLobby YES}"
ARGS+=(${LOBBYARG[@]+"${LOBBYARG[@]}"})
if [ "$MODE" = demo ]; then ARGS+=(-BarDemo $DEMO); else ARGS+=(-BarHost $IP -BarPort "$PORT"); fi
# Lines from the app's stdout and stderr, each led by the Mac's time (for the GPU figures).
stamp() { perl -MTime::HiRes=time -ne 'BEGIN{$|=1} printf "%.2f %s", time, $_'; }

if [ -n "${DEVICE:-}" ]; then
  dc() { xcrun devicectl device copy "$1" --device "$DEVICE" --domain-type appDataContainer \
           --domain-identifier "$BUNDLE" --source "$2" --destination "$3" > /dev/null 2>"$OUT/copy.err"; }
  put() { dc to "$1" "$W/$2" || { echo "copy to the phone failed for $2:"; cat "$OUT/copy.err"; return 1; }; }
  get() { dc from "$W/$1" "$OUT/$(basename "$1")" || true; }
  shot() { xcrun devicectl device capture screenshot --device "$DEVICE" --destination "$1" > /dev/null 2>&1 && echo "screenshot $(basename "$1")"; }
  launch() {
    xcrun devicectl device process launch --device "$DEVICE" --terminate-existing --console \
      --environment-variables "$ENVJSON" "$BUNDLE" -- "${ARGS[@]}" 2>&1 | stamp > "$OUT/console.txt" &
    CONPID=$!
  }
else
  SIMDEV=${SIM:-bar-headless}
  C=$(xcrun simctl get_app_container "$SIMDEV" "$BUNDLE" data) || exit 2
  put() { mkdir -p "$(dirname "$C/$W/$2")" && cp "$1" "$C/$W/$2"; }
  get() { cp "$C/$W/$1" "$OUT/$(basename "$1")" 2>/dev/null || true; }
  shot() { xcrun simctl io "$SIMDEV" screenshot "$1" > /dev/null 2>&1 && echo "screenshot $(basename "$1")"; }
  launch() {
    xcrun simctl terminate "$SIMDEV" "$BUNDLE" 2>/dev/null
    # simctl passes SIMCTL_CHILD_* to the app without the prefix
    eval "$(python3 -c 'import json,sys; [print(f"export SIMCTL_CHILD_{k}={v}") for k,v in json.loads(sys.argv[1]).items()]' "$ENVJSON")"
    [ "${SOUND:-}" = 1 ] && export SIMCTL_CHILD_SOUND=1   # silent otherwise (SimAudio.swift)
    xcrun simctl launch --console-pty --terminate-running-process "$SIMDEV" "$BUNDLE" "${ARGS[@]}" 2>&1 | stamp > "$OUT/console.txt" &
    CONPID=$!
  }
fi
alive() { kill -0 $CONPID 2>/dev/null; }   # the console stream ends with the app

pull() { for f in app.log infolog.txt springsettings.cfg; do get $f; done; get LuaUI/Config/bar-perf.log; }

echo "perf run $NAME, mode $MODE, $([ -n "${DEVICE:-}" ] && echo "device $DEVICE" || echo "simulator $SIMDEV")"
put "$ASSETS/perf_bench.lua" LuaUI/Widgets/perf_bench.lua || exit 1
put "$OUT/plan.txt" LuaUI/Config/bar-perf-plan.txt || exit 1
put "$OUT/empty" LuaUI/Config/bar-perf.log || exit 1
[ "$MODE" = demo ] && { put "$ASSETS/$DEMO" $DEMO || exit 1; }

if [ "$MODE" = live ]; then
  host_prepare "$TIMEOUT"
  RUN=$HRUNS/$NAME
  hsh "test ! -e $RUN" || { echo "$RUN exists on $HOST" >&2; exit 2; }
  GAME=${GAME:-$(newest_game)}
  echo "host: $GAME at 1x on port $PORT ($HOST)"
  hsh "cd ~; TIMEOUT=$TIMEOUT nohup $HLIVE $RUN $IP $PORT --speed 1 --game \"$GAME\" > $RUN.out 2>&1 < /dev/null &"
  host_started "$RUN"
fi

launch
t0=$(date +%s)
seen=""   # segments already photographed
while :; do
  sleep 10
  pull
  el=$(( $(date +%s) - t0 ))
  last=$(grep "^t=" "$OUT/bar-perf.log" 2>/dev/null | tail -1)
  [ -n "$last" ] && echo "$el s: $(echo "$last" | grep -oE ' (seg|phase|f|fps|mem|avail)=[^ ]*' | tr '\n' ' ')"
  # Two screenshots per segment while it is measured, 25 s apart.
  seg=$(grep "^event phase=measure" "$OUT/bar-perf.log" 2>/dev/null | tail -1 | sed -nE 's/.*seg=([^ ]+).*/\1/p')
  if [ -n "$seg" ] && ! grep -qx "$seg" <<< "$seen"; then
    seen=$(printf '%s\n%s' "$seen" "$seg")
    ( shot "$OUT/shot-$seg-1.png"; sleep 25; shot "$OUT/shot-$seg-2.png" ) &
  fi
  grep -q "^event done" "$OUT/bar-perf.log" 2>/dev/null && { echo "bench done at $el s"; break; }
  alive || { echo "app gone at $el s"; break; }
  [ $el -gt "$TIMEOUT" ] && { echo "timeout after $el s"; break; }
done
sleep 8; pull
put "$OUT/plan-off.txt" LuaUI/Config/bar-perf-plan.txt > /dev/null   # the widget stays off in later games
kill $CONPID 2>/dev/null
[ -z "${DEVICE:-}" ] && xcrun simctl terminate "$SIMDEV" "$BUNDLE" 2>/dev/null
if [ "$MODE" = live ]; then hsh "pkill -f '[w]rite-dir .*$RUN'"; host_report "$RUN"; fi
echo "logs in $OUT"
echo
python3 "$HERE/perf-report.py" "$OUT"
