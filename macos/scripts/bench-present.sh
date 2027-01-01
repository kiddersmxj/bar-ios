#!/bin/bash
# bench-present.sh NAME WIDTH HEIGHT [VAR=VALUE...]: one 90 s spectated game on zink at
# WIDTH x HEIGHT window points, under BAR_WRAP as render-test. The VAR=VALUE pairs go to the
# environment (SDLEGL_PRESENT=copy, SDLEGL_SCALE=2, VK_DRIVER_FILES=...).
# Prints the FPS samples and the mean of the settled ones (t >= 50 s).
set -e
B=${BAR_BUILD_ROOT:-$HOME/build/bar}
. $B/scripts/env.sh   # wrap: BAR_WRAP render-test, or directly
name=$1 w=$2 h=$3; shift 3
cfg=$B/run/$name.cfg
sed -E -e "s/^(XResolution|XResolutionWindowed) = .*/\1 = $w/" \
       -e "s/^(YResolution|YResolutionWindowed) = .*/\1 = $h/" $B/data/springsettings.cfg > $cfg
[ -n "$SPIKE_SHOTS" ] && echo "SpikeShots = $SPIKE_SHOTS" >> $cfg
cd $B/run
# MoltenVK logs the reason a pipeline fails to compile at level 2 (errors).
export MVK_CONFIG_LOG_LEVEL=${MVK_CONFIG_LOG_LEVEL:-2}
wrap render-test env "$@" $B/scripts/tlimit 150 $B/scripts/spring-zink \
  --write-dir $B/data -config $cfg aivsai.txt > $B/run/$name.out 2>&1 || true
cp $B/data/infolog.txt $B/run/$name.log
grep -hE "\[sdlegl\]|ZINK|zink:|Error|mvk-error" $B/run/$name.log $B/run/$name.out | sort | uniq -c | sort -rn | head -8
grep "\[spike\] t=" $B/run/$name.log | sed -E 's/.*t=([0-9]+) fps=([0-9]+).*/\1 \2/' |
  awk -v n="$name" '{s=s" "$2} $1>=50{t+=$2;c++} END{printf "%s settled mean %.1f over %d samples:%s\n", n, c?t/c:0, c, s}'
