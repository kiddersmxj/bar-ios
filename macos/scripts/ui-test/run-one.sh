#!/bin/bash
# Runs one live test widget in a BAR Mobile skirmish on the Mac and prints its result.
#
#   run-one.sh NAME TEST SCRIPT SECONDS [GAMEFILE]
#
#   NAME      write dir BAR_BUILD_ROOT-uitest/NAME/, wiped and made fresh each run
#   TEST      a widget from widgets/tests/ without .lua, e.g. mobile_hud_test
#   SCRIPT    a start script in this dir: redcomet.txt, fallendell.txt (one human on
#             Armada, a BARb ally, a BARb foe, fixed starts), pregame.txt or
#             pregame-draft.txt (the same on Red Comet with start boxes 0.2 wide, which
#             keep the test's tap off the crater rim, StartPosType 2,
#             the second with draft_mode=random)
#   SECONDS   wall clock limit for the engine; the tests quit on their own before it
#   GAMEFILE  the BAR Mobile .sdz (default: $GAMEFILE). The start script's game name
#             comes from its modinfo.lua, "BAR Mobile <version> (<BAR version>)"
#
# Files it expects next to it: the start scripts and tests/TEST.lua (copied from the
# repo's widgets/tests/). The repo's config/phone/springsettings.cfg goes in as
# phone.cfg; the run gets that plus a 2556 x 1179 window (the iPhone 15's pixels),
# TouchNotchMask 1 and Sound 0. Maps, BAR and the engine come from BAR_BUILD_ROOT
# (default ~/build/bar).
# EXTRA_CFG (env) adds settings lines after these, e.g. a 852 x 393 window when the
# Mac's display is narrower than 2556 (SDL cuts the window to the display).
# PROFILE=pc (env) leaves the phone profile out: BAR's own first start settings, as on a
# PC, for reference shots of plain BAR.
# Afterwards: DIR/infolog.txt, DIR/screenshots/, DIR/run.log.
#
# From a checkout of the repo, MAC being the build Mac (BAR_MAC):
#   scp macos/scripts/ui-test/* config/phone/springsettings.cfg BUILT.sdz MAC:build/bar-uitest/
#   scp widgets/tests/*.lua MAC:build/bar-uitest/tests/
#   (move springsettings.cfg to phone.cfg on the Mac, or name it so in the scp)
# On the Mac:
#   cd ~/build/bar-uitest && ./run-one.sh hud mobile_hud_test redcomet.txt 300 bar-mobile-0.24t-test-32096-66fbac2.sdz
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
B=${BAR_BUILD_ROOT:-$HOME/build/bar}
. "$B/scripts/env.sh"   # wrap: BAR_WRAP render-test, or directly
[ $# -ge 4 ] || { sed -n 3,15p "$0"; exit 2; }
NAME=$1 TEST=$2 SCRIPT=$3 SECS=$4 GAMEFILE=${5:-${GAMEFILE:-}}
[ -f "$GAMEFILE" ] || GAMEFILE=$HERE/$GAMEFILE
[ -f "$GAMEFILE" ] || { echo "no game archive: ${5:-${GAMEFILE:-}}"; exit 2; }
[ -f "$HERE/tests/$TEST.lua" ] || { echo "no $HERE/tests/$TEST.lua"; exit 2; }
[ -f "$HERE/$SCRIPT" ] || { echo "no $HERE/$SCRIPT"; exit 2; }

# The game name, as the engine reads it from the archive's modinfo.lua
GAME=${GAME:-$(unzip -p "$GAMEFILE" modinfo.lua | python3 -c '
import re, sys
s = sys.stdin.read()
print(re.search(r"name = \"([^\"]+)\"", s).group(1), re.search(r"version = \"([^\"]+)\"", s).group(1))')}

# A fresh write dir: the game copied in, the rest of the content linked to $B/data
DIR=$B-uitest/$NAME
rm -rf "$DIR"
mkdir -p "$DIR/games" "$DIR/LuaUI/Widgets"
cp "$GAMEFILE" "$DIR/games/"
for d in maps packages pool rapid; do ln -s "$B/data/$d" "$DIR/$d"; done
# the engine's archive cache kept across runs, as in run-user.sh: BAR is hashed once, not
# at every fresh write dir (minutes on the external volume)
mkdir -p "$B-uitest/cache"
ln -s "$B-uitest/cache" "$DIR/cache"
cp "$HERE/tests/$TEST.lua" "$DIR/LuaUI/Widgets/"
# draft.txt and draft-solo.txt also take MAP (default Red Comet Remake 1.8) and DRAFT
# (BAR's draft_mode: random, the default, skill, captain, fair, or disabled for plain
# start boxes) from the environment
sed -e "s/@GAME@/$GAME/" -e "s/@MAP@/${MAP:-Red Comet Remake 1.8}/" -e "s/@DRAFT@/${DRAFT:-random}/" \
	"$HERE/$SCRIPT" > "$DIR/script.txt"

# The phone profile, then the Mac's window in place of full screen. Later lines win.
{
	[ "${PROFILE:-phone}" = pc ] || cat "$HERE/phone.cfg"
	echo "Fullscreen = 0"
	echo "WindowBorderless = 0"
	echo "XResolutionWindowed = 2556"
	echo "YResolutionWindowed = 1179"
	echo "WindowPosX = 0"
	echo "WindowPosY = 0"
	echo "TouchNotchMask = 1"
	echo "Sound = 0"
	# EXTRA_CFG: more settings lines, e.g. "TouchTestFilm = 1" for a frame per 0.2 s
	[ -n "${EXTRA_CFG:-}" ] && printf '%s\n' "$EXTRA_CFG"
} > "$DIR/springsettings.cfg"

echo "== $NAME: $TEST on $SCRIPT, $GAME, limit ${SECS}s"
START=$(date +%s)
cd "$DIR" && wrap render-test "$B/scripts/tlimit" "$SECS" \
	"$B/scripts/spring-zink" --write-dir "$DIR" "$DIR/script.txt" > "$DIR/run.log" 2>&1
CODE=$?
TOOK=$(( $(date +%s) - START ))

# The test's own lines, then the counts
TAGS='\[(buildtest|touchtest|orderstest|hudtest|menutest|pretest|pgtest|groupstest|rangetest|paritytest|drafttest)\]'
grep -a -E "$TAGS" "$DIR/infolog.txt" 2>/dev/null | sed -E 's/^\[t=[^]]*\]//'
PASS=$(grep -a -c -E "$TAGS PASS" "$DIR/infolog.txt" 2>/dev/null)
FAIL=$(grep -a -c -E "$TAGS FAIL" "$DIR/infolog.txt" 2>/dev/null)
ERRS=$(grep -a -c -E 'Error in|\[LuaUI\].*[Ee]rror' "$DIR/infolog.txt" 2>/dev/null)
echo "== $NAME: ${PASS:-0} PASS, ${FAIL:-0} FAIL, $ERRS Lua error lines, exit $CODE, ${TOOK}s"
