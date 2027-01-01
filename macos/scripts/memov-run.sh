#!/bin/bash
# memov-run.sh NAME SECS (run from BAR_BUILD_ROOT/memov as run.sh) [VAR=VALUE...]: one MoltenVK game with the phone profile (as mem/fast.sh),
# mtlacct.dylib injected, footprint sampled each second; footprint -v at SNAPS seconds. Under BAR_WRAP as mem-profile.
B=${BAR_BUILD_ROOT:-$HOME/build/bar}; . $B/scripts/env.sh; M=$B/memov; name=$1 secs=$2; shift 2
cfg=$M/$name.cfg
grep -vE "^(Fullscreen|XResolution|YResolution|XResolutionWindowed|YResolutionWindowed|RenderScale) " $B/run/phone-base.cfg > $cfg
printf "Fullscreen = 0\nXResolution = 1278\nYResolution = 590\nXResolutionWindowed = 1278\nYResolutionWindowed = 590\n" >> $cfg
cat $M/phone.extra >> $cfg; [ -f $M/$name.extra ] && cat $M/$name.extra >> $cfg
wd=$M/wd-$name; rm -rf $wd; mkdir -p $wd/cache
for d in LuaUI maps packages pool rapid uikeys.txt; do ln -s $B/data/$d $wd/$d; done; ln -s $B/mem/games $wd/games
cd $B/run
export ZINK_ALLOW_NO_NULL_DESCRIPTOR=1 VK_DRIVER_FILES=${VK_DRIVER_FILES:-/opt/homebrew/etc/vulkan/icd.d/MoltenVK_icd.json}
export MVK_CONFIG_LOG_LEVEL=${MVK_CONFIG_LOG_LEVEL:-2} MESA_SHADER_CACHE_DIR=$wd/mesa-cache
export MTLACCT_LOG=$M/$name.acct
GAMEFILE=${GAMEFILE:-mobile6-aivsai.txt}
wrap mem-profile env "$@" $B/scripts/tlimit $secs $M/spring-zink --write-dir $wd -config $cfg $GAMEFILE > $M/$name.out 2>&1 &
sleep 0.5
pid=$(pgrep -n -f "engine/spring --write-dir $wd")
: > $M/$name.fp; s0=$(date +%s)
while kill -0 $pid 2>/dev/null; do
  footprint -p $pid -f bytes > $M/.fp.$name 2>/dev/null
  fp=$(awk '/phys_footprint:/{print int($2/1048576); exit}' $M/.fp.$name)
  cat=$(awk '/ IOAccelerator$/{a+=$1} /App-Specific Tag 1$/{mi+=$1} /\(graphics\)$/{g+=$1} / Malloc /{m+=$1} END{printf "mi=%d ioacc=%d gfx=%d malloc=%d", mi/1048576, a/1048576, g/1048576, m/1048576}' $M/.fp.$name)
  msg=$(grep -E "SetLoadMessage|\[spike\] t=" $wd/infolog.txt 2>/dev/null | tail -1 | sed -E "s/.*text=\"([^\"]*)\".*/\1/; s/.*(\[spike\] t=[0-9]+).*/\1/")
  el=$(( $(date +%s) - s0 ))
  [ -n "$R70" ] && r70=$(footprint -v -p $pid 2>/dev/null | awk "/^ +70[0-9a-f]+ -/{d+=\$6;n++} END{printf \"r70=%d/%d\", n, d*16/1024}") || r70=""
  cat="$cat $r70"
  echo "$el $fp $cat $msg" >> $M/$name.fp
  for s in $SNAPS; do [ $el -eq $s ] && [ ! -f $M/$name.v$s ] && { footprint -v -p $pid > $M/$name.v$s 2>&1; }; done
  sleep 1
done
wait; cp $wd/infolog.txt $M/$name.log; rm -f $M/.fp.$name
