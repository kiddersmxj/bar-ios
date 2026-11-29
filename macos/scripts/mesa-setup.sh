#!/bin/bash
set -e
. ~/build/bar/scripts/env.sh
export PATH=~/build/bar/mesa-venv/bin:$PATH:/opt/homebrew/opt/llvm/bin
cd ~/build/bar
meson setup mesa-build mesa-26.3.1 --prefix=$HOME/build/bar/mesa --buildtype=release \
  -Dgallium-drivers=zink -Dvulkan-drivers=kosmickrisp -Dplatforms=macos -Degl-native-platform=surfaceless \
  -Degl=enabled -Dglx=disabled -Dgbm=disabled -Dgles1=disabled -Dgles2=enabled -Dopengl=true \
  -Dllvm=enabled -Dshared-llvm=enabled -Dvideo-codecs= -Dtools= -Dvalgrind=disabled -Dlibunwind=disabled -Dzstd=enabled \
  -Dmoltenvk-dir=/opt/homebrew/opt/molten-vk -Dvulkan-loader-rpath=/opt/homebrew/lib
