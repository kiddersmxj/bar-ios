#!/bin/bash
# Runs one live test widget on plain BAR with the touch widgets as user widgets: no Touch
# overlay, no BAR Mobile archive. The user widget path of docs/touch.md.
#
#   run-user.sh NAME TEST SCRIPT SECONDS
#
#   NAME      write dir $RUNS/NAME/, wiped and made fresh each run
#   TEST      a widget from tests/ without .lua
#   SCRIPT    a start script in this dir (as run-one.sh); @GAME@ becomes $GAME
#   SECONDS   wall clock limit for the engine
#
# Env: GAME (default "Beyond All Reason test-32388-d38ff3c"), DATA (a data dir holding that
# rapid package and the maps, default BAR_BUILD_ROOT/swarm-r5/data), ENGINE (a dir with the
# engine's spring, default BAR_BUILD_ROOT/engine), RUNS (default BAR_BUILD_ROOT/swarm-r5/runs),
# EXTRA_CFG (more settings lines). The engine starts with BAR_TOUCH_INJECT=1 (/touchinject),
# with TouchToMouse, TouchConfigCaps and TouchHideCursor on and no archive overlays.
#
# Files it expects next to it: zink-engine, the start scripts, phone.cfg (config/phone/springsettings.cfg),
# tests/TEST.lua, widgets/*.lua (the user widget set: the repo's widgets/*.lua without the
# dev only perf_bench.lua, and widgets/user/*.lua) and include/*.lua (widgets/Include/). The
# widgets go to LuaUI/Widgets/ and the includes to LuaUI/Include/, as the app installs them.
# Afterwards: DIR/infolog.txt, DIR/screenshots/, DIR/run.log, and the run's counts on the
# last line, with the lines where BAR's handler refused or failed a user widget.
#
# From a checkout of the repo, MAC being the build Mac (BAR_MAC):
#   scp macos/scripts/ui-test/* MAC:build/bar/swarm-r5/ui/
#   scp config/phone/springsettings.cfg MAC:build/bar/swarm-r5/ui/phone.cfg
#   scp widgets/tests/*.lua MAC:build/bar/swarm-r5/ui/tests/
#   scp widgets/*.lua widgets/user/*.lua MAC:build/bar/swarm-r5/ui/widgets/  (not perf_bench.lua)
#   scp widgets/Include/*.lua MAC:build/bar/swarm-r5/ui/include/
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
B=${BAR_BUILD_ROOT:-$HOME/build/bar}
. "$B/scripts/env.sh"   # wrap: BAR_WRAP render-test, or directly
[ $# -ge 4 ] || { sed -n 2,16p "$0"; exit 2; }
NAME=$1 TEST=$2 SCRIPT=$3 SECS=$4
GAME=${GAME:-Beyond All Reason test-32388-d38ff3c}
DATA=${DATA:-$B/swarm-r5/data}
ENGINE=${ENGINE:-$B/engine}
RUNS=${RUNS:-$B/swarm-r5/runs}
[ -x "$ENGINE/spring" ] || { echo "no engine at $ENGINE/spring"; exit 2; }
[ -f "$HERE/tests/$TEST.lua" ] || { echo "no $HERE/tests/$TEST.lua"; exit 2; }
[ -f "$HERE/$SCRIPT" ] || { echo "no $HERE/$SCRIPT"; exit 2; }
ls "$HERE"/widgets/*.lua > /dev/null 2>&1 || { echo "no widgets in $HERE/widgets"; exit 2; }

# A fresh write dir: the content linked to DATA, our widgets as user widgets
DIR=$RUNS/$NAME
rm -rf "$DIR"
mkdir -p "$DIR/LuaUI/Widgets" "$DIR/LuaUI/Include"
for d in maps packages pool rapid; do ln -s "$DATA/$d" "$DIR/$d"; done
# the engine's archive cache kept across runs: a new BAR build is hashed once (minutes for
# 19000 files), not at every fresh write dir
mkdir -p "$RUNS/cache"
ln -s "$RUNS/cache" "$DIR/cache"
cp "$HERE"/widgets/*.lua "$DIR/LuaUI/Widgets/"
rm -f "$DIR/LuaUI/Widgets/perf_bench.lua"
cp "$HERE"/include/*.lua "$DIR/LuaUI/Include/"
cp "$HERE/tests/$TEST.lua" "$DIR/LuaUI/Widgets/"
# draft.txt and draft-solo.txt also take MAP and DRAFT, as in run-one.sh
sed -e "s/@GAME@/$GAME/" -e "s/@MAP@/${MAP:-Red Comet Remake 1.8}/" -e "s/@DRAFT@/${DRAFT:-random}/" \
	"$HERE/$SCRIPT" > "$DIR/script.txt"

{
	cat "$HERE/phone.cfg"
	echo "ArchiveOverlays ="
	echo "Fullscreen = 0"
	echo "WindowBorderless = 0"
	echo "XResolutionWindowed = 2556"
	echo "YResolutionWindowed = 1179"
	echo "WindowPosX = 0"
	echo "WindowPosY = 0"
	echo "TouchNotchMask = 1"
	echo "Sound = 0"
	# the touch v2 engine: fingers to the mouse on BAR's interface, phone config caps, no cursor
	echo "TouchToMouse = 1"
	echo "TouchConfigCaps = 1"
	echo "TouchHideCursor = 1"
	[ -n "${EXTRA_CFG:-}" ] && printf '%s\n' "$EXTRA_CFG"
} > "$DIR/springsettings.cfg"

echo "== $NAME: $TEST on $SCRIPT, $GAME, user widgets, engine $ENGINE, limit ${SECS}s"
START=$(date +%s)
cd "$DIR" && BAR_TOUCH_INJECT=1 wrap render-test "$B/scripts/tlimit" "$SECS" \
	"$HERE/zink-engine" "$ENGINE" --write-dir "$DIR" "$DIR/script.txt" > "$DIR/run.log" 2>&1
CODE=$?
TOOK=$(( $(date +%s) - START ))

TAGS='\[(buildtest|touchtest|orderstest|hudtest|menutest|pretest|pgtest|groupstest|rangetest|paritytest|pathtest|qgovtest|drafttest)\]'
grep -a -E "$TAGS" "$DIR/infolog.txt" 2>/dev/null | sed -E 's/^\[t=[^]]*\]//'
# BAR's handler on a user widget it refused or that failed to load
grep -a -E 'barwidgets\.lua|Blocked loading|Failed to load|Ignoring user copy|can only use their own|outside the (read|write) paths|not allowed|refus' \
	"$DIR/infolog.txt" 2>/dev/null | sed -E 's/^\[t=[^]]*\]//' | sort | uniq -c | sed 's/^/refused? /'
# our widgets' own load lines
grep -a -E '(Touch Input|Touch Camera|Touch Layout|Mobile [A-Za-z]+|Phone Widget Set|Quality [Gg]overnor):|Not loading widget|Switched .* back on|not available to user widgets' "$DIR/infolog.txt" 2>/dev/null \
	| sed -E 's/^\[t=[^]]*\]//' | sort | uniq -c | sort -rn | head -40 | sed "s/^/widget: /"
PASS=$(grep -a -c -E "$TAGS PASS" "$DIR/infolog.txt" 2>/dev/null)
FAIL=$(grep -a -c -E "$TAGS FAIL" "$DIR/infolog.txt" 2>/dev/null)
ERRS=$(grep -a -c -E 'Error in|\[LuaUI\].*[Ee]rror' "$DIR/infolog.txt" 2>/dev/null)
echo "== $NAME: ${PASS:-0} PASS, ${FAIL:-0} FAIL, $ERRS Lua error lines, exit $CODE, ${TOOK}s"
