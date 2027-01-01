#!/bin/bash
# Placing the commander by touch in each start mode and map, on one touch path, through
# run-one.sh (the Touch overlay, a BAR Mobile archive) or run-user.sh (user widgets on
# plain BAR), with widgets/tests/draft_place_test.lua. Prints the placement line, any FAIL and the counts of each run.
#
#   draft-all.sh overlay GAMEFILE
#   draft-all.sh user
#
# Needs the maps in the data dir's maps/: Red Comet Remake 1.8, All That Glitters v2.2,
# Comet Catcher Remake 1.8. EXTRA_CFG passes through (a 852 x 393 window on a narrow
# display).
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
[ $# -ge 1 ] || { sed -n 2,11p "$0"; exit 2; }
PATHNAME=$1 GAMEFILE=${2:-}
# write dir suffix, start script, map, draft mode
while read -r name script map draft; do
	map=${map//_/ }
	if [ "$PATHNAME" = user ]; then
		MAP=$map DRAFT=$draft "$HERE/run-user.sh" "draft-u-$name" draft_place_test "$script" 240 | grep -a -E "FAIL|PASS commander|^== .*PASS"
	else
		MAP=$map DRAFT=$draft "$HERE/run-one.sh" "draft-o-$name" draft_place_test "$script" 240 "$GAMEFILE" | grep -a -E "FAIL|PASS commander|^== .*PASS"
	fi
done <<'EOF'
atg-random-ally draft.txt All_That_Glitters_v2.2 random
atg-random-solo draft-solo.txt All_That_Glitters_v2.2 random
comet-random-solo draft-solo.txt Comet_Catcher_Remake_1.8 random
comet-skill-ally draft.txt Comet_Catcher_Remake_1.8 skill
redcomet-fair-ally draft.txt Red_Comet_Remake_1.8 fair
redcomet-captain-solo draft-solo.txt Red_Comet_Remake_1.8 captain
redcomet-boxes-ally draft.txt Red_Comet_Remake_1.8 disabled
EOF
