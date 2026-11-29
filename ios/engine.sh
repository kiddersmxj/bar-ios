#!/bin/bash
# Configure and build spring-headless for iOS from ~/build/bar/ios/recoil.
#   PLAT=sim|dev engine.sh configure|build|all
# Build tree ~/build/bar/ios/build-$PLAT, install ~/build/bar/ios/engine-$PLAT.
# Compiles in Mac build leases of at most 13 minutes each.
set -u
. "$(dirname "$0")/env.sh"
B=$IOS/build-$PLAT
configure() {
  rm -rf "$B"; mkdir -p "$B"
  # Same float settings as the macOS ARM64 build that passes sync.md: the engine's
  # own CMake adds -ffp-contract=off for arm64. -O2 as RelWithDebInfo, minus -g to
  # keep the tree small (debug info does not change code).
  lease cmake -S "$IOS/recoil" -B "$B" "${IOS_CMAKE[@]}" \
    -DCMAKE_BUILD_TYPE=RELWITHDEBINFO \
    -DCMAKE_C_FLAGS_RELWITHDEBINFO="-O2 -DNDEBUG" -DCMAKE_CXX_FLAGS_RELWITHDEBINFO="-O2 -DNDEBUG" \
    -DCMAKE_INSTALL_PREFIX="$IOS/engine-$PLAT" -DINSTALL_PORTABLE=ON -DMACOSX_BUNDLE=OFF \
    -DAI_TYPES=NONE -DBUILD_spring-legacy=OFF -DBUILD_spring-dedicated=OFF -DBUILD_spring-headless=ON \
    -DBUILD_TESTING=OFF -DBUILD_UNITSYNC=OFF \
    -DCMAKE_EXE_LINKER_FLAGS="-L$PREFIX/lib -lpng16 -ljpeg -lz" \
    > "$B/configure.log" 2>&1 || { echo "[engine] configure failed"; grep -A8 "CMake Error" "$B/configure.log" | head -60; exit 1; }
  echo "[engine] configured"
}
build() {
  while :; do
    lease ~/build/bar/scripts/tlimit 780 ninja -k 0 -C "$B" install-spring-headless > "$B/build.log" 2>&1
    rc=$?
    [ $rc -eq 124 ] && { echo "[engine] batch hit the limit, next batch $(grep -c '^\[' "$B/build.log") lines"; continue; }
    [ $rc -eq 75 ] && { echo "[engine] cancelled, retry in 10 min"; sleep 600; continue; }
    echo "[engine] exit $rc"; [ $rc -eq 0 ] || grep -B2 -A12 "error:\|FAILED" "$B/build.log" | head -150
    return $rc
  done
}
case ${1:-all} in configure) configure ;; build) build ;; all) configure && build ;; esac
