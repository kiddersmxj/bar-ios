#!/bin/bash
# Runs the live tests through run-user.sh (plain BAR, the touch widgets as user widgets, no
# overlay) and writes each run's last line to $RUNS/summary.txt.
#
#   all-user.sh [NAME...]     only the named runs when given
#
# GAME, DATA, ENGINE and RUNS as in run-user.sh. mobile_pregame_test looks for the pregame
# overrides' Ready hook, which this path does not have; user_path_test checks Ready instead.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
RUNS=${RUNS:-$HOME/build/bar/swarm-r5/runs}
mkdir -p "$RUNS"
OUT=$RUNS/summary.txt
: > "$OUT"

# write dir, test widget, start script, wall clock limit in seconds
while read -r name test script secs; do
	if [ $# -gt 0 ] && ! printf '%s\n' "$@" | grep -qx "$name"; then
		continue
	fi
	"$HERE/run-user.sh" "$name" "$test" "$script" "$secs" > "$RUNS/$name.out" 2>&1
	tail -1 "$RUNS/$name.out" | tee -a "$OUT"
done <<'EOF'
path user_path_test pregame.txt 300
gestures touch_live_test redcomet.txt 420
build-fallendell mobile_build_test fallendell.txt 300
hud mobile_hud_test redcomet.txt 300
menu phone_menu_test redcomet.txt 300
orders mobile_orders_test redcomet.txt 300
groups mobile_groups_test redcomet.txt 300
ranges build_ranges_test redcomet.txt 200
EOF
echo "summary in $OUT, each run's lines in $RUNS/NAME.out"
