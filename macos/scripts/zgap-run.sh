#!/bin/bash
# zgap-run.sh NAME [VAR=VALUE...]: one spectated game with the Zink gap probe, under BAR_WRAP.
set -e
B=${BAR_BUILD_ROOT:-$HOME/build/bar}; . $B/scripts/env.sh; Z=$B/zgap; name=$1; shift
mkdir -p $Z/data/LuaUI/Widgets $Z/run
for d in maps packages pool rapid games; do [ -e $B/data/$d ] && ln -sfn $B/data/$d $Z/data/$d; done
cp $Z/zgap_test.lua $Z/data/LuaUI/Widgets/
sed -E -e "s/^(XResolution|XResolutionWindowed) = .*/\1 = 1280/" \
       -e "s/^(YResolution|YResolutionWindowed) = .*/\1 = 720/" $B/data/springsettings.cfg > $Z/run/$name.cfg
rm -rf $Z/data/screenshots
cd $Z/run
wrap render-test env "$@" $B/scripts/tlimit 240 $B/scripts/spring-zink \
  --write-dir $Z/data -config $Z/run/$name.cfg $B/run/aivsai.txt > $Z/run/$name.out 2>&1 || true
cp $Z/data/infolog.txt $Z/run/$name.log
mkdir -p $Z/shots; for f in $Z/data/screenshots/*.png; do [ -e "$f" ] && cp "$f" $Z/shots/$name.png; done
grep -a "\[zgap\]" $Z/run/$name.log
grep -ahiE "zink|warning: some|fillMode|logicop" $Z/run/$name.out $Z/run/$name.log | sort | uniq -c | sort -rn | head -12
