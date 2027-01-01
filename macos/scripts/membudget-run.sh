#!/bin/bash
# membudget-run.sh NAME DEMO PLAN SECS [VAR=VALUE...]: replay DEMO on the Mac with the phone
# profile and the low tier, BC hidden (bcmask, like an iPhone before the A17 Pro), the window
# at the phone's half size, perf_bench.lua driving the camera and skips from PLAN and
# mem_log.lua writing Lua heap sizes. Samples footprint each second with its categories.
# Run from ~/build/bar-mem on mac-host (copied there as run.sh) inside a metal lease:
#   wrap render-test ./run.sh b0 fd2v2.sdfz plan-fd.txt 900
# ENGINE (default ~/build/bar-mem/engine) holds spring; MEMEXTRA=file adds settings;
# MTLACCT=1 injects mtlacct.dylib; GLTRACE=1 sets SDLEGL_GLTRACE.
B=${BAR_BUILD_ROOT:-$HOME/build/bar}; M=~/build/bar-mem; name=$1 demo=$2 plan=$3 secs=$4; shift 4
ENGINE=${ENGINE:-$M/engine}
wd=$M/wd-$name; rm -rf $wd; mkdir -p $wd/cache $wd/games $wd/LuaUI/Widgets $wd/LuaUI/Config
for d in maps packages pool rapid; do ln -s $B/data/$d $wd/$d; done
for g in ${GAMES:-~/build/bar-perf/games}/*.sdz; do ln -s "$(readlink -f $g)" $wd/games/; done
cp $M/perf_bench.lua $M/mem_log.lua $EXTRAWIDGETS $wd/LuaUI/Widgets/
sed "s/^run=.*/run=$name/" $plan > $wd/LuaUI/Config/bar-perf-plan.txt
cp $demo $wd/
cfg=$wd/springsettings.cfg
python3 ~/build/bar-quality/tier.py $M/springsettings.cfg $M/tiers.cfg low > $cfg
printf "Fullscreen = 0\nXResolution = 1278\nYResolution = 590\nXResolutionWindowed = 1278\nYResolutionWindowed = 590\nBarQualityTier = low\n" >> $cfg
printf "Sound = 0\n" >> $cfg
[ -n "$MEMEXTRA" ] && cat $MEMEXTRA >> $cfg
cd $wd
export SDL_AUDIODRIVER=dummy
export ZINK_ALLOW_NO_NULL_DESCRIPTOR=1 VK_DRIVER_FILES=$B/bc/bcmask_icd.json
export MVK_CONFIG_LOG_LEVEL=2 MESA_SHADER_CACHE_DIR=$M/mesa-cache
export MESA_LOADER_DRIVER_OVERRIDE=zink MESA_GL_VERSION_OVERRIDE=4.6COMPAT MESA_GLSL_VERSION_OVERRIDE=460
inject=$B/mesa/lib/libsdlegl.dylib
[ -n "$MTLACCT" ] && { inject=$inject:$M/mtlacct.dylib; export MTLACCT_LOG=$M/$name.acct; }
[ -n "$GLTRACE" ] && export SDLEGL_GLTRACE=$M/$name.trace
: > $M/$name.fp; s0=$(date +%s)
( while sleep $( [ "${fr:--1}" -lt 0 ] 2>/dev/null && echo 0.1 || echo 1 ); do pid=$(pgrep -n -f "$ENGINE/spring --write-dir $wd"); [ -n "$pid" ] || continue
    footprint -p $pid -f bytes > $wd/fp.tmp 2>/dev/null
    fp=$(awk '/phys_footprint:/{print int($2/1048576); exit}' $wd/fp.tmp)
    echo "${fp:-0} 2303 0" > $wd/m.tmp; cp $wd/m.tmp $wd/LuaUI/Config/bar-memory.txt; mv $wd/m.tmp $wd/bar-memory.txt
    cat=$(awk '/App-Specific Tag 1$/{mi+=$1} / IOAccelerator$/{a+=$1} /\(graphics\)$/{g+=$1} / Malloc /{m+=$1} END{printf "mi=%d ioacc=%d gfx=%d malloc=%d", mi/1048576, a/1048576, g/1048576, m/1048576}' $wd/fp.tmp)
    fr=$(grep -a "f=" $wd/infolog.txt 2>/dev/null | tail -1 | sed -E 's/.*\[f=0*([0-9-]+)\].*/\1/')
    msg=$(grep -a SetLoadMessage $wd/infolog.txt 2>/dev/null | tail -1 | sed -E 's/.*text="([^"]*)".*/\1/')
    echo "$(( $(date +%s) - s0 )) $fp $cat f=$fr $msg" >> $M/$name.fp
    for s in $SNAPS; do [ "$fr" -ge "$s" ] 2>/dev/null && [ ! -f $M/$name.v$s ] && footprint -v -p $pid > $M/$name.v$s 2>&1; done
    for s in $MSLAT; do [ "$fr" -ge "$s" ] 2>/dev/null && [ ! -f $M/$name.msl$s ] && malloc_history $pid -callTree -ignoreThreads -collapseRecursion > $M/$name.msl$s 2>&1; done
    [ -n "$HEAPAT" ] && [ "$fr" -ge "$HEAPAT" ] 2>/dev/null && [ ! -f $M/$name.heap ] && { heap -s $pid > $M/$name.heap 2>&1; vmmap --summary $pid > $M/$name.vmmap 2>&1; }
  done ) &
F=$!
export MEM_INJECT=$inject MEM_ENGINE=$ENGINE
# DYLD_* is set in spring-mem, last: macOS strips it on the way through bash and env
env "$@" $B/scripts/tlimit $secs $M/spring-mem --write-dir $wd $wd/$(basename $demo) > $M/$name.out 2>&1
kill $F; cp $wd/infolog.txt $M/$name.log; cp $wd/LuaUI/Config/bar-memlog.txt $M/$name.lua 2>/dev/null; cp $wd/LuaUI/Config/bar-perf.log $M/$name.perf 2>/dev/null
