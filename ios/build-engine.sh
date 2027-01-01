#!/bin/bash
# Build the iOS engines from nothing, on an Apple Silicon Mac with Xcode and Homebrew's
# cmake ninja pkgconf bison flex llvm. Fetches every source at the revision pinned in
# ios/pins.sh, applies patches/ in order, and builds the graphical engine (with BARb) and
# spring-headless for the iPhone and the iOS Simulator, with the libraries, Mesa and
# MoltenVK the app links. Everything goes under BAR_BUILD_ROOT (env.sh).
#   ios/build-engine.sh [step...]          (default: every step, in this order)
#     check    the tools are there
#     fetch    pinned tarballs into dl/, SHA-256 checked; MoltenVK unpacked into dl-moltenvk/
#     recoil   recoil/: the pinned Recoil and its submodules, patches/recoil/base committed, tagged
#     source   ios/recoil-gfx/: its export with the patch series (prepare-source.sh, AI=1);
#              ios/recoil links to it, so both engines build from the same source
#     deps     ios/prefix-{sim,dev}/: the engine's libraries (build-deps.sh)
#     mesa     ios-mesa-{sim,dev}/lib/libbar-mesa.a: Mesa with patches/mesa, zink only (ios/mesa)
#     engines  ios/engine-gfx-{sim,dev}/ (and -frameworks) and ios/engine-{sim,dev}/ (engine.sh)
# A finished step is skipped next time while its inputs are unchanged; FORCE=1 redoes it.
# The app build (ios/App) then reads these trees.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/env.sh"
R=$BAR_BUILD_ROOT
STAMPS=$R/.stamps
mkdir -p "$R/dl" "$IOS" "$STAMPS"
say() { echo "[build-engine] $*"; }
die() { echo "[build-engine] $*" >&2; exit 1; }
sum() { cat "$@" 2>/dev/null | shasum -a 256 | cut -c1-16; }

# Each step has a key made from its inputs; a step whose stamp holds the same key is done.
key() {
  case $1 in
    check) echo 1 ;;
    fetch) sum "$HERE/pins.sh" ;;
    recoil) echo "$RECOIL_COMMIT $RECOIL_TAG $(sum "$BAR_REPO"/patches/recoil/base/*.patch)" ;;
    source) echo "$(key recoil) $(sum "$BAR_REPO"/patches/recoil/*.patch "$HERE/prepare-source.sh")" ;;
    deps) echo "$(key fetch) $(sum "$HERE/build-deps.sh" "$HERE/env.sh")" ;;
    mesa) echo "$(key fetch) $(sum "$BAR_REPO"/patches/mesa/*.patch "$HERE"/mesa/*.sh)" ;;
    engines) echo "$(key source) $(key deps) $(sum "$HERE/engine.sh")" ;;
  esac
}

step_check() {
  [ "$(uname -s) $(uname -m)" = "Darwin arm64" ] || die "needs an Apple Silicon Mac"
  xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1 || die "no iOS SDK: install Xcode and run xcode-select"
  xcrun --sdk iphonesimulator --show-sdk-path >/dev/null 2>&1 || die "no iOS Simulator SDK in Xcode"
  local t miss=
  for t in cmake ninja pkg-config python3 git curl shasum; do command -v $t >/dev/null || miss="$miss $t"; done
  [ -x /opt/homebrew/opt/bison/bin/bison ] || miss="$miss bison"
  [ -x /opt/homebrew/opt/flex/bin/flex ] || miss="$miss flex"
  [ -x /opt/homebrew/opt/llvm/bin/llvm-objcopy ] || miss="$miss llvm"
  [ -z "$miss" ] || die "missing:$miss (brew install cmake ninja pkgconf bison flex llvm python)"
  say "tools ok, building into $R${BAR_WRAP:+, steps under $BAR_WRAP}"
}

# fetch FILE: download a pinned tarball into dl/ unless it is there with the right hash.
fetch() {
  local f=$1 line url want got
  line=$(printf '%s\n' "$PINNED_SOURCES" | awk -v f="$f" '$1 == f')
  [ -n "$line" ] || die "$f is not pinned in pins.sh"
  url=$(echo "$line" | awk '{print $2}'); want=$(echo "$line" | awk '{print $3}')
  if [ -f "$R/dl/$f" ] && [ "$(shasum -a 256 "$R/dl/$f" | cut -d' ' -f1)" = "$want" ]; then return 0; fi
  curl -fL --retry 3 -sS -o "$R/dl/$f.part" "$url" || die "download failed: $url"
  got=$(shasum -a 256 "$R/dl/$f.part" | cut -d' ' -f1)
  [ "$got" = "$want" ] || { rm -f "$R/dl/$f.part"; die "$f: SHA-256 $got, pinned $want"; }
  mv "$R/dl/$f.part" "$R/dl/$f"
  say "fetched $f"
}

step_fetch() {
  local f
  for f in $(printf '%s\n' "$PINNED_SOURCES" | awk 'NF {print $1}'); do fetch "$f"; done
  # MoltenVK: the static iPhone slice as released, the Simulator slice thinned to arm64.
  local x=MoltenVK/MoltenVK/static/MoltenVK.xcframework M=$R/dl-moltenvk
  rm -rf "$M"; mkdir -p "$M"
  tar -x -C "$M" -f "$R/dl/MoltenVK-all.tar" MoltenVK/LICENSE MoltenVK/MoltenVK/include \
    "$x/ios-arm64/libMoltenVK.a" "$x/ios-arm64_x86_64-simulator/libMoltenVK.a"
  mkdir -p "$M/$x/ios-arm64-simulator"
  lipo "$M/$x/ios-arm64_x86_64-simulator/libMoltenVK.a" -thin arm64 -output "$M/$x/ios-arm64-simulator/libMoltenVK.a"
  rm -rf "$M/$x/ios-arm64_x86_64-simulator"
  say "MoltenVK $MOLTENVK_VERSION in $M"
}

step_recoil() {
  local d=$R/recoil p paths
  rm -rf "$d"; git init -q "$d"
  git -C "$d" remote add origin "$RECOIL_GIT"
  git -C "$d" fetch -q --depth 1 origin "$RECOIL_COMMIT"
  git -C "$d" checkout -q -b "ios-$RECOIL_TAG" FETCH_HEAD
  # Every submodule except the skirmish AIs, and BARb (offline skirmish).
  paths=$(git -C "$d" config -f .gitmodules --get-regexp '\.path$' | awk '{print $2}' | grep -v '^AI/Skirmish/' || true)
  git -C "$d" submodule -q update --init --recursive --depth 1 -- $paths AI/Skirmish/BARb
  for p in "$BAR_REPO"/patches/recoil/base/*.patch; do git -C "$d" apply "$p"; say "applied base/$(basename "$p")"; done
  git -C "$d" add -A
  git -C "$d" -c user.name=bar-ios -c user.email=bar-ios@localhost commit -qm "upstream fixes (patches/recoil/base)"
  git -C "$d" tag -f "$RECOIL_TAG" HEAD >/dev/null
  say "recoil $(git -C "$d" describe --tags) at $RECOIL_COMMIT plus base"
}

step_source() {
  AI=1 SRC=$R/recoil DST=$IOS/recoil-gfx "$HERE/prepare-source.sh" "$BAR_REPO/patches/recoil"
  ln -sfn recoil-gfx "$IOS/recoil"
}

step_deps() {
  local line f d p
  rm -rf "$IOS/src"; mkdir -p "$IOS/src"
  for f in $(printf '%s\n' "$PINNED_SOURCES" | awk 'NF {print $1}'); do
    case $f in mesa-*|MoltenVK-*) continue ;; esac
    tar -x -C "$IOS/src" -f "$R/dl/$f"
  done
  for p in sim dev; do PLAT=$p "$HERE/build-deps.sh" || die "deps $p failed"; done
}

step_mesa() {
  local m=$R/mesa-$MESA_VERSION p
  rm -rf "$m"; tar -x -C "$R" -f "$R/dl/mesa-$MESA_VERSION.tar.xz"
  for p in "$BAR_REPO"/patches/mesa/*.patch; do patch -s -p1 -d "$m" < "$p"; say "applied mesa/$(basename "$p")"; done
  if [ ! -x "$R/mesa-venv/bin/meson" ]; then
    rm -rf "$R/mesa-venv"; python3 -m venv "$R/mesa-venv"
    "$R/mesa-venv/bin/pip" install -q $MESA_PY
  fi
  for p in sim dev; do
    "$HERE/mesa/setup.sh" $p > "$R/ios-mesa-setup-$p.log" 2>&1 || { tail -30 "$R/ios-mesa-setup-$p.log"; die "mesa setup $p failed"; }
    "$HERE/mesa/build.sh" $p > "$R/ios-mesa-build-$p.log" 2>&1 || true   # the final dylib links fail (build.sh)
    "$HERE/mesa/static.sh" $p || { tail -30 "$R/ios-mesa-build-$p.log"; die "mesa $p: objects missing"; }
  done
}

step_engines() {
  local p
  for p in sim dev; do
    PLAT=$p GFX=1 AI=1 "$HERE/engine.sh" all || die "graphical engine $p failed"
    PLAT=$p "$HERE/engine.sh" all || die "headless engine $p failed"
  done
}

steps=${*:-check fetch recoil source deps mesa engines}
for s in $steps; do
  declare -F "step_$s" >/dev/null || die "no step $s"
  k=$(key "$s")
  if [ "$s" != check ] && [ "${FORCE:-0}" != 1 ] && [ "$(cat "$STAMPS/$s" 2>/dev/null)" = "$k" ]; then say "$s: done before, skipped"; continue; fi
  t0=$(date +%s); say "$s ..."
  rm -f "$STAMPS/$s"
  "step_$s"
  echo "$k" > "$STAMPS/$s"
  say "$s done in $(( ($(date +%s) - t0) / 60 )) min $(( ($(date +%s) - t0) % 60 )) s"
done
say "engines in $IOS: engine-gfx-{sim,dev} (+ -frameworks), engine-{sim,dev}; Mesa in $R/ios-mesa-{sim,dev}; MoltenVK in $R/dl-moltenvk"
