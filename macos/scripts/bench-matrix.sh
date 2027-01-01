#!/bin/bash
# bench-matrix.sh ROUNDS: copy vs direct present, KosmicKrisp and MoltenVK, at 720p,
# iPhone 15 native (2556x1179) and half of it. Each run waits until no compiler is
# running on the Mac, so other builds do not skew the numbers. Results: run/matrix.txt
B=${BAR_BUILD_ROOT:-$HOME/build/bar}
MVK="ZINK_ALLOW_NO_NULL_DESCRIPTOR=1 VK_DRIVER_FILES=/opt/homebrew/etc/vulkan/icd.d/MoltenVK_icd.json"
no_builds() { while pgrep -q -x clang || pgrep -q -x clang++ || pgrep -q -x ninja; do sleep 20; done; }
run() {  # name w h env...
  no_builds
  echo "$(date +%H:%M) load $(sysctl -n vm.loadavg)" >> $B/run/matrix.txt
  $B/scripts/bench-present.sh "$@" | tail -1 >> $B/run/matrix.txt
}
for r in $(seq ${1:-2}); do
  run kk-copy-720-$r 1280 720 SDLEGL_PRESENT=copy
  run kk-direct-720-$r 1280 720
  run kk-copy-2556-$r 2556 1179 SDLEGL_PRESENT=copy
  run kk-direct-2556-$r 2556 1179
  run kk-direct-1278x2-$r 1278 590 SDLEGL_SCALE=2
  run kk-copy-1278-$r 1278 590 SDLEGL_PRESENT=copy
  run kk-direct-1278-$r 1278 590
  run mvk-copy-720-$r 1280 720 SDLEGL_PRESENT=copy $MVK
  run mvk-direct-720-$r 1280 720 $MVK
  run mvk-direct-2556-$r 2556 1179 $MVK
  run mvk-direct-1278-$r 1278 590 $MVK
done
echo done >> $B/run/matrix.txt
