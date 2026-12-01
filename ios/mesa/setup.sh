#!/bin/bash
# setup.sh dev|sim [vk-driver]: configure Mesa (zink + a Vulkan driver) for iOS on mac-host.
# Host tools (mesa_clc, vtn_bindgen2, kk_clc) come from the macOS build tree. That
# tree is deleted after each macOS install, so the copies kept in mesa-hosttools serve then.
set -e
. ~/build/bar/scripts/env.sh
plat=${1:-dev}; vk=${2:-kosmickrisp}
B=~/build/bar
export PATH=$B/mesa-venv/bin:$B/mesa-hosttools:$PATH
mkdir -p $B/mesa-hosttools
for t in compiler/clc/mesa_clc compiler/spirv/vtn_bindgen2 kosmickrisp/clc/kk_clc; do
  if [ -f $B/mesa-build/src/$t ]; then cp -p $B/mesa-build/src/$t $B/mesa-hosttools/
  else [ -x $B/mesa-hosttools/${t##*/} ] || { echo "no ${t##*/}: build macOS Mesa first" >&2; exit 1; }; fi
done
$B/scripts/ios-mesa/cross-ios.sh $plat > $B/ios-mesa-$plat.cross
# Zink on Apple always wants MoltenVK headers; Homebrew's are the same on iOS.
extra=(-Dmoltenvk-dir=/opt/homebrew/opt/molten-vk)
[ "$vk" = moltenvk ] && extra+=(-Dvulkan-drivers=)
[ "$vk" = kosmickrisp ] && extra+=(-Dvulkan-drivers=kosmickrisp)
rm -rf $B/ios-mesa-build-$plat
meson setup $B/ios-mesa-build-$plat $B/mesa-26.3.1 --cross-file $B/ios-mesa-$plat.cross \
  --prefix=$B/ios-mesa-$plat --buildtype=release \
  -Dgallium-drivers=zink "${extra[@]}" -Dplatforms=macos -Degl-native-platform=surfaceless \
  -Degl=enabled -Dglx=disabled -Dgbm=disabled -Dgles1=disabled -Dgles2=enabled -Dopengl=true \
  -Dllvm=disabled -Dmesa-clc=system -Dprecomp-compiler=system -Dvideo-codecs= -Dtools= \
  -Dvalgrind=disabled -Dlibunwind=disabled -Dzstd=disabled -Dexpat=disabled -Dxmlconfig=disabled \
  -Dbuild-tests=false
