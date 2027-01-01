#!/bin/bash
# Runs widgets/tests/touch_engine_test.lua in plain BAR (no Touch overlay) on the Mac
# with an engine that has Recoil touch-v2-0001, and prints its result.
#
#   touch-engine.sh NAME [SECONDS]
#
#   NAME      write dir BAR_BUILD_ROOT-uitest/NAME/, wiped and made fresh each run
#   SECONDS   wall clock limit for the engine (default 300)
#
# Env: SPRING_ZINK picks the engine wrapper (default BAR_BUILD_ROOT/scripts/spring-zink),
# GAME the BAR build (default "Beyond All Reason test-32096-66fbac2"), DIRBASE the
# parent of the write dir (default BAR_BUILD_ROOT-uitest). Settings: the phone profile
# (phone.cfg next to this script) with no overlays, a 2556 x 1179 window, Sound 0, and
# TouchToMouse, TouchHideCursor and TouchConfigCaps on. The engine starts with
# BAR_TOUCH_INJECT=1, which /touchinject needs. Start script: pregame.txt.
# Afterwards: DIR/infolog.txt, DIR/screenshots/, DIR/run.log.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
B=${BAR_BUILD_ROOT:-$HOME/build/bar}
. "$B/scripts/env.sh"   # wrap: BAR_WRAP render-test, or directly
[ $# -ge 1 ] || { sed -n 3,9p "$0"; exit 2; }
NAME=$1 SECS=${2:-300}
GAME=${GAME:-Beyond All Reason test-32096-66fbac2}
ZINK=${SPRING_ZINK:-$B/scripts/spring-zink}
DIR=${DIRBASE:-$B-uitest}/$NAME
[ -f "$HERE/tests/touch_engine_test.lua" ] || { echo "no $HERE/tests/touch_engine_test.lua"; exit 2; }

rm -rf "$DIR"
mkdir -p "$DIR/LuaUI/Widgets"
for d in games maps packages pool rapid; do [ -e "$B/data/$d" ] && ln -s "$B/data/$d" "$DIR/$d"; done
cp "$HERE/tests/touch_engine_test.lua" "$DIR/LuaUI/Widgets/"
sed "s/@GAME@/$GAME/" "$HERE/pregame.txt" > "$DIR/script.txt"
{
	cat "$HERE/phone.cfg"
	echo "ArchiveOverlays ="
	echo "Fullscreen = 0"
	echo "WindowBorderless = 0"
	echo "XResolutionWindowed = 2556"
	echo "YResolutionWindowed = 1179"
	echo "WindowPosX = 0"
	echo "WindowPosY = 0"
	echo "Sound = 0"
	echo "TouchToMouse = 1"
	echo "TouchHideCursor = 1"
	echo "TouchConfigCaps = 1"
	[ -n "${EXTRA_CFG:-}" ] && printf '%s\n' "$EXTRA_CFG"
} > "$DIR/springsettings.cfg"

echo "== $NAME: touch_engine_test, $GAME, limit ${SECS}s"
START=$(date +%s)
cd "$DIR" && BAR_TOUCH_INJECT=1 wrap render-test "$B/scripts/tlimit" "$SECS" \
	"$ZINK" --write-dir "$DIR" "$DIR/script.txt" > "$DIR/run.log" 2>&1
CODE=$?
TOOK=$(( $(date +%s) - START ))
grep -a '\[enginetouch\]' "$DIR/infolog.txt" 2>/dev/null | sed -E 's/^\[t=[^]]*\]//'
PASS=$(grep -a -c '\[enginetouch\] PASS' "$DIR/infolog.txt" 2>/dev/null)
FAIL=$(grep -a -c '\[enginetouch\] FAIL' "$DIR/infolog.txt" 2>/dev/null)
ERRS=$(grep -a -c -E 'Error in|\[LuaUI\].*[Ee]rror' "$DIR/infolog.txt" 2>/dev/null)
echo "== $NAME: ${PASS:-0} PASS, ${FAIL:-0} FAIL, $ERRS Lua error lines, exit $CODE, ${TOOK}s"
