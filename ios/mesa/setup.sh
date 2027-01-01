#!/bin/bash
# setup.sh dev|sim: configure Mesa (zink, no Vulkan driver of its own: MoltenVK is linked
# into the app) for iOS, from $BAR_BUILD_ROOT/mesa-$MESA_VERSION (unpacked and patched by
# build-engine.sh) into $BAR_BUILD_ROOT/ios-mesa-build-$plat.
# Zink on Apple includes MoltenVK's headers: the pinned release's, unpacked by build-engine.sh.
set -e
plat=${1:-dev}
. "$(dirname "$0")/../env.sh"
B=$BAR_BUILD_ROOT
export PATH=$B/mesa-venv/bin:/opt/homebrew/opt/bison/bin:/opt/homebrew/opt/flex/bin:$PATH
unset PKG_CONFIG_LIBDIR
"$IOS_SCRIPTS/mesa/cross-ios.sh" "$plat" > "$B/ios-mesa-$plat.cross"
rm -rf "$B/ios-mesa-build-$plat"
wrap ios-build meson setup "$B/ios-mesa-build-$plat" "$B/mesa-$MESA_VERSION" --cross-file "$B/ios-mesa-$plat.cross" \
  --prefix="$B/ios-mesa-$plat" --buildtype=release \
  -Dgallium-drivers=zink -Dvulkan-drivers= -Dmoltenvk-dir="$B/dl-moltenvk/MoltenVK" \
  -Dplatforms=macos -Degl-native-platform=surfaceless \
  -Degl=enabled -Dglx=disabled -Dgbm=disabled -Dgles1=disabled -Dgles2=enabled -Dopengl=true \
  -Dllvm=disabled -Dvideo-codecs= -Dtools= \
  -Dvalgrind=disabled -Dlibunwind=disabled -Dzstd=disabled -Dexpat=disabled -Dxmlconfig=disabled \
  -Dbuild-tests=false
