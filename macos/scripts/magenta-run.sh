#!/bin/bash
# magenta-run.sh NAME MESALIB [ICD]: phone profile game (UseLuaMemPools 0, TextureDetail 1, SMFTextureStreaming 1) with BC hidden by bcmask unless ICD is given, screenshots at 40 and 70 s. Runs from BAR_BUILD_ROOT/mag/ on the Mac.
B=${BAR_BUILD_ROOT:-$HOME/build/bar}; . $B/scripts/env.sh; M=$B/mag; name=$1; lib=$2; icd=${3:-$B/bc/bcmask_icd.json}
cfg=$M/$name.cfg
grep -vE "^(Fullscreen|XResolution|YResolution|XResolutionWindowed|YResolutionWindowed|RenderScale) " $B/run/phone-base.cfg > $cfg
printf "Fullscreen = 0\nXResolution = 1278\nYResolution = 590\nXResolutionWindowed = 1278\nYResolutionWindowed = 590\nSpikeShots = 40 70\n" >> $cfg
cat $B/mem/m1.extra >> $cfg
wd=$M/wd-$name; rm -rf $wd; mkdir -p $wd/cache
for d in LuaUI games maps packages pool rapid uikeys.txt; do ln -s $B/data/$d $wd/$d; done
cd $B/run
export ZINK_ALLOW_NO_NULL_DESCRIPTOR=1 VK_DRIVER_FILES=$icd MVK_CONFIG_LOG_LEVEL=2 MESA_SHADER_CACHE_DIR=$wd/mesa-cache MESALIB=$lib
wrap render-test $B/scripts/tlimit ${TL:-110} $B/bc/spring-zink --write-dir $wd -config $cfg ${GAMEFILE:-aivsai.txt} > $M/$name.out 2>&1
cp $wd/infolog.txt $M/$name.log
echo "pipeline failures: $(grep -c "vkCreateGraphicsPipelines failed" $M/$name.out)  sampler errors: $(grep -c "texture2d<float> sampler " $M/$name.out)"
grep "\[spike\] t=" $M/$name.log | sed -E "s/.*t=([0-9]+) fps=([0-9]+).*/\1:\2/" | tr "\n" " "; echo
ls $wd/screenshots 2>/dev/null
