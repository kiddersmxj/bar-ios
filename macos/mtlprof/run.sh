#!/bin/bash
# run.sh NAME PLAN SECS [TIER] [KEY=VALUE...]: the Mac GPU profile (docs/graphics.md, GPU
# time on phones). Replays the 0.12 reference demo with the phone profile and TIER
# (default medium) at 1278x590, BC hidden like an A16, VSync off, gpu_bisect.lua driving
# the steps from PLAN and mtlprof.dylib logging real GPU time. KEY=VALUE lines go into
# the settings. Run from ~/build/bar-gpu on mac-host inside a metal lease:
#   wrap render-test ./run.sh g1 plan1.txt 600
# Output: NAME.prof (mtlprof), NAME.gpu (widget steps), NAME.con (console, Mac epoch
# stamps, MoltenVK performance lines), NAME.log (infolog). PASSES=0 skips pass timing.
B=${BAR_BUILD_ROOT:-$HOME/build/bar}; G=~/build/bar-gpu; name=$1 plan=$2 secs=$3; shift 3
tier=medium; case ${1:-} in low|medium|high) tier=$1; shift ;; esac
wd=$G/wd-$name; rm -rf $wd; mkdir -p $wd/cache $wd/games $wd/LuaUI/Widgets $wd/LuaUI/Config
for d in maps packages pool rapid; do ln -s $B/data/$d $wd/$d; done
for g in $G/games/*.sdz; do ln -s "$(readlink -f $g)" $wd/games/; done
cp $G/gpu_bisect.lua $wd/LuaUI/Widgets/
cp $plan $wd/LuaUI/Config/bar-gpu-plan.txt
cp $G/demo.sdfz $wd/
cfg=$wd/springsettings.cfg
python3 ~/build/bar-quality/tier.py $G/springsettings.cfg $G/tiers.cfg $tier > $cfg
printf "Fullscreen = 0\nXResolution = 1278\nYResolution = 590\nXResolutionWindowed = 1278\nYResolutionWindowed = 590\nBarQualityTier = $tier\nSound = 0\nVSync = 0\nVSyncGame = 0\n" >> $cfg
for kv in "$@"; do echo "${kv%%=*} = ${kv#*=}" >> $cfg; done
cd $wd
export SDL_AUDIODRIVER=dummy ALSOFT_DRIVERS=null
export ZINK_ALLOW_NO_NULL_DESCRIPTOR=1 VK_DRIVER_FILES=${VKICD:-$B/bc/bcmask_icd.json}
export MVK_CONFIG_LOG_LEVEL=3 MVK_CONFIG_PERFORMANCE_TRACKING=1 MVK_CONFIG_PERFORMANCE_LOGGING_FRAME_COUNT=${MVKFRAMES:-120}
export MESA_SHADER_CACHE_DIR=$G/mesa-cache
export MESA_LOADER_DRIVER_OVERRIDE=zink MESA_GL_VERSION_OVERRIDE=4.6COMPAT MESA_GLSL_VERSION_OVERRIDE=460
export MTLPROF_LOG=$G/$name.prof MTLPROF_PASSES=${PASSES:-1}
export MEM_INJECT=$B/mesa/lib/libsdlegl.dylib:$G/mtlprof.dylib MEM_ENGINE=${ENGINEDIR:-$G/engine}
# after "luaoff" the widget is gone: measure 14 s more, then end the game
( while sleep 1; do grep -q "event luaoff" $wd/LuaUI/Config/bar-gpu.log 2>/dev/null && break; done
  sleep 14; pkill -f "engine/spring --write-dir $wd" ) &
W=$!
$B/scripts/tlimit $secs $G/spring-gpu --write-dir $wd $wd/demo.sdfz 2>&1 \
  | python3 -u -c 'import sys,time
for l in sys.stdin: sys.stdout.write("%.2f %s" % (time.time(), l))' > $G/$name.con
kill $W 2>/dev/null
cp -R $wd/screenshots $G/$name-shots 2>/dev/null
cp $wd/infolog.txt $G/$name.log; cp $wd/LuaUI/Config/bar-gpu.log $G/$name.gpu 2>/dev/null
rm -rf $wd
