#!/bin/bash
# Runs every live test widget in turn on one BAR Mobile archive, through run-one.sh,
# and writes the result lines of each to ~/build/bar-uitest/summary.txt.
#
#   all.sh GAMEFILE
#
# Each run has its own write dir under ~/build/bar-uitest/ (named in the list below)
# with its infolog.txt and screenshots/. A full pass takes about 10 minutes. pregame_ghost_test logs no PASS or
# FAIL: it passes when it reaches "done" and its four screenshots look right.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
[ $# -ge 1 ] || { sed -n 2,8p "$0"; exit 2; }
GAMEFILE=$1
OUT=~/build/bar-uitest/summary.txt
: > "$OUT"

# write dir, test widget, start script, wall clock limit in seconds
while read -r name test script secs; do
	"$HERE/run-one.sh" "$name" "$test" "$script" "$secs" "$GAMEFILE" > ~/build/bar-uitest/$name.out 2>&1
	tail -1 ~/build/bar-uitest/$name.out | tee -a "$OUT"
done <<'EOF'
build-redcomet mobile_build_test redcomet.txt 300
build-fallendell mobile_build_test fallendell.txt 300
pregame mobile_pregame_test pregame.txt 300
pregame-draft mobile_pregame_test pregame-draft.txt 300
gestures touch_live_test redcomet.txt 420
hud mobile_hud_test redcomet.txt 300
orders mobile_orders_test redcomet.txt 300
groups mobile_groups_test redcomet.txt 300
menu phone_menu_test redcomet.txt 300
pregame-ghost pregame_ghost_test pregame.txt 300
ranges build_ranges_test redcomet.txt 200
parity ranges_parity_test redcomet.txt 240
EOF
echo "summary in $OUT, each run's lines in ~/build/bar-uitest/NAME.out"
