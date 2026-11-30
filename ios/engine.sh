#!/bin/bash
# Configure and build the engine for iOS.
#   PLAT=sim|dev [GFX=1 [NO_SOUND=1]] engine.sh configure|build|all
# spring-headless from ~/build/bar/ios/recoil: build tree build-$PLAT, install engine-$PLAT.
# GFX=1, the graphical engine from ~/build/bar/ios/recoil-gfx: build-gfx-$PLAT, engine-gfx-$PLAT.
# ETAG=-name uses a tree of one's own: recoil-gfx-name, build-gfx-name-$PLAT, engine-gfx-name-$PLAT
# (prepare-source.sh with DST=~/build/bar/ios/recoil-gfx-name makes the source).
# Compiles in Mac build leases of at most 13 minutes each.
set -u
. "$(dirname "$0")/env.sh"
if [ "${GFX:-0}" = 1 ]; then
  E=${ETAG:-}
  SRCT=$IOS/recoil-gfx$E B=$IOS/build-gfx$E-$PLAT INST=$IOS/engine-gfx$E-$PLAT TARGET=install-spring-legacy
  SEL=(-DBUILD_spring-legacy=ON -DBUILD_spring-headless=OFF)
  # Sound through OpenAL Soft from the prefix (build-deps.sh openal), never the SDK's
  # OpenAL.framework. NO_SOUND=1 builds without sound.
  if [ "${NO_SOUND:-0}" = 1 ]; then SEL+=(-DNO_SOUND=ON); else
    SEL+=(-DNO_SOUND=OFF -DOPENAL_INCLUDE_DIR="$PREFIX/include/AL" -DOPENAL_LIBRARY="$PREFIX/lib/libopenal.a")
    SNDLIBS="-framework CoreAudio -framework AudioToolbox -framework CoreFoundation"
  fi
else
  SRCT=$IOS/recoil B=$IOS/build-$PLAT INST=$IOS/engine-$PLAT TARGET=install-spring-headless
  SEL=(-DBUILD_spring-legacy=OFF -DBUILD_spring-headless=ON)
fi
configure() {
  rm -rf "$B"; mkdir -p "$B"
  # Same float settings as the macOS ARM64 build that passes sync.md: the engine's
  # own CMake adds -ffp-contract=off for arm64. -O2 as RelWithDebInfo, minus -g to
  # keep the tree small (debug info does not change code).
  lease cmake -S "$SRCT" -B "$B" "${IOS_CMAKE[@]}" \
    -DCMAKE_BUILD_TYPE=RELWITHDEBINFO \
    -DCMAKE_C_FLAGS_RELWITHDEBINFO="-O2 -DNDEBUG" -DCMAKE_CXX_FLAGS_RELWITHDEBINFO="-O2 -DNDEBUG" \
    -DCMAKE_INSTALL_PREFIX="$INST" -DINSTALL_PORTABLE=ON -DMACOSX_BUNDLE=OFF \
    -DAI_TYPES=NONE -DBUILD_spring-dedicated=OFF "${SEL[@]}" \
    -DBUILD_TESTING=OFF -DBUILD_UNITSYNC=OFF \
    -DCMAKE_EXE_LINKER_FLAGS="-L$PREFIX/lib -lpng16 -ljpeg -lz ${SNDLIBS:-}" \
    > "$B/configure.log" 2>&1 || { echo "[engine] configure failed"; grep -A8 "CMake Error" "$B/configure.log" | head -60; exit 1; }
  echo "[engine] configured"
}
build() {
  while :; do
    lease ~/build/bar/scripts/tlimit 780 ninja -k 0 -C "$B" $TARGET > "$B/build.log" 2>&1
    rc=$?
    [ $rc -eq 124 ] && { echo "[engine] batch hit the limit, next batch $(grep -c '^\[' "$B/build.log") lines"; continue; }
    [ $rc -eq 75 ] && { echo "[engine] cancelled, retry in 10 min"; sleep 600; continue; }
    echo "[engine] exit $rc"; [ $rc -eq 0 ] || grep -B2 -A12 "error:\|FAILED" "$B/build.log" | head -150
    return $rc
  done
}
case ${1:-all} in configure) configure ;; build) build ;; all) configure && build ;; esac
