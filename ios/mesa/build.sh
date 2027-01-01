#!/bin/bash
# build.sh dev|sim: compile the iOS Mesa build tree (setup.sh) under BAR_WRAP.
# The dylib links at the end fail (the Vulkan driver is not in the link); static.sh
# needs only the objects and archives, so a failed final link is expected.
plat=${1:-dev}
. "$(dirname "$0")/../env.sh"
export PATH=$BAR_BUILD_ROOT/mesa-venv/bin:$PATH
wrap ios-build ninja -k 0 -C "$BAR_BUILD_ROOT/ios-mesa-build-$plat"
