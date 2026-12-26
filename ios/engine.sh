#!/bin/bash
# Configure and build the engine for iOS.
#   PLAT=sim|dev [GFX=1 [NO_SOUND=1]] engine.sh configure|build|all
# spring-headless from ~/build/bar/ios/recoil: build tree build-$PLAT, install engine-$PLAT
# (with ETAG=-name: recoil-name, build-name-$PLAT, engine-name-$PLAT).
# GFX=1, the graphical engine from ~/build/bar/ios/recoil-gfx: build-gfx-$PLAT, engine-gfx-$PLAT.
# ETAG=-name uses a tree of one's own: recoil-gfx-name, build-gfx-name-$PLAT, engine-gfx-name-$PLAT
# (prepare-source.sh with DST=~/build/bar/ios/recoil-gfx-name makes the source).
# AI=1 also builds the C AI interface and BARb (the tree needs AI=1 prepare-source.sh)
# and puts them into the install's AI/ dir, for offline skirmish (docs/offline.md).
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
  E=${ETAG:-}
  SRCT=$IOS/recoil$E B=$IOS/build$E-$PLAT INST=$IOS/engine$E-$PLAT TARGET=install-spring-headless
  SEL=(-DBUILD_spring-legacy=OFF -DBUILD_spring-headless=ON)
fi
AIS=(-DAI_TYPES=NONE)
if [ "${AI:-0}" = 1 ]; then
  AIS=(-DAI_TYPES=NATIVE "-DAI_EXCLUDE_REGEX=^(CppTestAI|NullAI|CircuitAI)$")
  TARGET="$TARGET C-AIInterface BARb"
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
    "${AIS[@]}" -DBUILD_spring-dedicated=OFF "${SEL[@]}" \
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
    [ $rc -eq 0 ] && [ "${AI:-0}" = 1 ] && install_ai
    return $rc
  done
}
# The AI interface and BARb. Their data (AIInfo.lua, configs, scripts) go where the engine
# looks for them, the install's AI/<kind>/<name>/<version>/. The code goes into two
# frameworks beside the install, $INST-frameworks/{AIInterface,BARb}.framework: iOS loads
# code only from a signed framework in the app. The app embeds and signs them and names
# their folder in BAR_AI_FRAMEWORKS (Recoil ios-0006).
install_ai() {
  local ci=$INST/AI/Interfaces/C/0.1 bb=$INST/AI/Skirmish/BARb/stable
  rm -rf "$INST/AI" "$INST-frameworks"; mkdir -p "$ci" "$bb" "$INST-frameworks"
  cp "$SRCT/AI/Interfaces/C/data/InterfaceInfo.lua" "$ci/"
  cp -R "$SRCT/AI/Skirmish/BARb/data/." "$bb/"
  ai_framework AI/Interfaces/C/data/libAIInterface.dylib AIInterface || return 1
  ai_framework AI/Skirmish/BARb/data/libSkirmishAI.dylib BARb || return 1
  echo "[engine] AI installed: data $(du -sh "$INST/AI" | cut -f1), frameworks $(du -sh "$INST-frameworks" | cut -f1)"
}
# CMake links each AI as a Mach-O bundle; a framework needs a dylib. Same link command,
# -dynamiclib with an install name in place of -bundle.
ai_framework() {
  local out=$1 name=$2 dir=$INST-frameworks/$2.framework cmd plat
  mkdir -p "$dir"
  cmd=$(ninja -C "$B" -t commands "$out" | tail -1 | sed -e 's/^: && //' -e 's/ && :$//')
  case $cmd in *" -bundle "*" -o $out "*) ;; *) echo "[engine] unexpected link line for $out" >&2; return 1 ;; esac
  cmd=$(printf '%s' "$cmd" | sed -e "s| -bundle | -dynamiclib -install_name @rpath/$name.framework/$name |" -e "s| -o $out | -o $dir/$name |")
  (cd "$B" && eval "$cmd") || return 1
  plat=$([ "$PLAT" = sim ] && echo iPhoneSimulator || echo iPhoneOS)
  cat > "$dir/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>$name</string>
<key>CFBundleIdentifier</key><string>com.example.bar.ai.$(echo "$name" | tr 'A-Z' 'a-z')</string>
<key>CFBundleName</key><string>$name</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleSupportedPlatforms</key><array><string>$plat</string></array>
<key>MinimumOSVersion</key><string>17.0</string>
</dict></plist>
PLIST
}
case ${1:-all} in configure) configure ;; build) build ;; all) configure && build ;; esac
