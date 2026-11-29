#!/bin/bash
. ~/build/bar/scripts/env.sh
cd ~/build/bar
exec wrap engine-configure cmake -S recoil -B recoil-build -G Ninja \
  -DCMAKE_BUILD_TYPE=RELWITHDEBINFO -DINSTALL_PORTABLE=ON -DMACOSX_BUNDLE=OFF \
  -DCMAKE_INSTALL_PREFIX=$HOME/build/bar/engine -DAI_TYPES=NATIVE -DCMAKE_PREFIX_PATH=/opt/homebrew -DOPENAL_INCLUDE_DIR=/opt/homebrew/opt/openal-soft/include/AL -DOPENAL_LIBRARY=/opt/homebrew/opt/openal-soft/lib/libopenal.dylib
