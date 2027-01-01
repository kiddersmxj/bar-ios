#!/bin/bash
# cache-run.sh NAME SECS [VAR=VALUE...] (run from BAR_BUILD_ROOT/cache as run.sh): one MoltenVK game with the
# phone profile, Mesa's shader cache in CACHE (default BAR_BUILD_ROOT/cache/mesa-NAME, kept between runs),
# MoltenVK performance tracking on, under BAR_WRAP as render-test. Prints load seconds and compile totals; logs in NAME.out, NAME.log.
B=${BAR_BUILD_ROOT:-$HOME/build/bar}; . $B/scripts/env.sh; C=$B/cache; name=$1 secs=$2; shift 2
cfg=$C/$name.cfg
grep -vE "^(Fullscreen|XResolution|YResolution|XResolutionWindowed|YResolutionWindowed|RenderScale) " $B/run/phone-base.cfg > $cfg
printf "Fullscreen = 0\nXResolution = 1278\nYResolution = 590\nXResolutionWindowed = 1278\nYResolutionWindowed = 590\nSpikeShots = 0\n" >> $cfg
cat $B/memov/phone.extra >> $cfg
wd=$C/wd-$name; rm -rf $wd; mkdir -p $wd
for d in LuaUI maps packages pool rapid uikeys.txt; do ln -s $B/data/$d $wd/$d; done; ln -s $B/mem/games $wd/games
cd $B/run
export ZINK_ALLOW_NO_NULL_DESCRIPTOR=1 VK_DRIVER_FILES=/opt/homebrew/etc/vulkan/icd.d/MoltenVK_icd.json
export MESA_SHADER_CACHE_DIR=${CACHE:-$C/mesa-$name} MESA_SHADER_CACHE_SHOW_STATS=1
export MVK_CONFIG_LOG_LEVEL=${MVK_CONFIG_LOG_LEVEL:-3} MVK_CONFIG_PERFORMANCE_TRACKING=1
export MVK_CONFIG_ACTIVITY_PERFORMANCE_LOGGING_STYLE=${MVK_CONFIG_ACTIVITY_PERFORMANCE_LOGGING_STYLE:-2}
t0=$(python3 -c 'import time; print(time.time())')
wrap render-test env "$@" $B/scripts/tlimit $secs $B/scripts/spring-zink --write-dir $wd -config $cfg ${GAMEFILE:-mobile6-aivsai.txt} > $C/$name.out 2>&1
cp $wd/infolog.txt $C/$name.log
# Load: engine start to the first [spike] line (first frame in game), from the infolog clock.
load=$(awk -F'[=\\]]' '/\[spike\] t=/{print $2; exit}' $C/$name.log)
echo "$name: load_to_first_frame=$load cache=$(du -sh $MESA_SHADER_CACHE_DIR 2>/dev/null | cut -f1)"
grep -aE "Shader library|MSL|pipeline|Pipeline|disk cache|hits|misses" $C/$name.out | grep -av "^\[mvk-info\] Created" | tail -25
