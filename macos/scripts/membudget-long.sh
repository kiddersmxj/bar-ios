#!/bin/bash
# membudget-long.sh NAME EXTRA.cfg DEMO PLAN SECS [VAR=VALUE...]: round four long run, Low tier, BC hidden, mtlacct, sound to the null backend
B=${BAR_BUILD_ROOT:-$HOME/build/bar}
cd $B-mem
N=$1; X=$2; D=$3; P=$4; S=$5; shift 5
L="$BAR_WRAP mem-profile --"
MTLACCT=1 ENGINE=${ENGINE:-$B-mem/r4/engine} GAMES=$B-mem/games12 MEMEXTRA=$B-mem/$X $L ./run.sh $N $D $P $S MallocLargeCache=0 ALSOFT_DRIVERS=null MVK_CONFIG_USE_COMMAND_POOLING=0 "$@" > $N.lease 2>&1
cp wd-$N/springsettings.cfg $N.cfg; ls wd-$N/screenshots 2>/dev/null > $N.shots; mkdir -p shots-$N; cp wd-$N/screenshots/* shots-$N/ 2>/dev/null; rm -rf wd-$N
