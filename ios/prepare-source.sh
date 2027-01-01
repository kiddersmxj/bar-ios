#!/bin/bash
# Make the iOS engine source tree $BAR_BUILD_ROOT/ios/recoil: a clean export of the
# shared checkout's HEAD and submodules (never its working tree, which other work
# patches), as a local git repo, with patches/recoil/0*.patch applied and committed, ios-*.patch, touch-*.patch, mem-*.patch, astc-*.patch, cache-*.patch, net-*.patch, perf-*.patch and restart-*.patch applied on top.
#   prepare-source.sh PATCH_DIR
# DST picks another tree (the graphical build uses $BAR_BUILD_ROOT/ios/recoil-gfx).
# SYNCDBG=1 also applies syncdbg-*.patch (Mac replay builds only).
# AI=1 also exports BARb (AI/Skirmish/BARb), for the offline skirmish build (docs/content.md).
# SRC picks another checkout to export (default $BAR_BUILD_ROOT/recoil).
set -eu
PATCHES=$(cd "$1" && pwd)
. "$(dirname "$0")/env.sh"
SRC=${SRC:-$BAR_BUILD_ROOT/recoil}
DST=${DST:-$IOS/recoil}
rm -rf "$DST"; mkdir -p "$DST"
git -C "$SRC" archive HEAD | tar -x -C "$DST"
git -C "$SRC" submodule foreach --quiet --recursive 'echo $displaypath' | while read -r sm; do
  # No AI on the phone, except BARb for an offline build (AI=1).
  case $sm in AI/Skirmish/BARb) [ "${AI:-0}" = 1 ] || continue ;; AI/Skirmish/*) continue ;; esac
  mkdir -p "$DST/$sm"
  git -C "$SRC/$sm" archive HEAD | tar -x -C "$DST/$sm"
done
cd "$DST"
git init -q && git add -A && git -c user.name=ios -c user.email=ios@localhost commit -qm "Recoil $(git -C "$SRC" rev-parse --short HEAD) export"
for p in "$PATCHES"/0*.patch; do git apply "$p"; echo "applied $(basename "$p")"; done
git add -A && git -c user.name=ios -c user.email=ios@localhost commit -qm "shared patches"
# The engine takes its version from git describe: give it the shared checkout's tag,
# so the build reports the same version as the host (demos and games check it).
git tag "$(git -C "$SRC" describe --tags)"
# iOS patches stay uncommitted, so `git diff` in the tree is the iOS change set.
for p in "$PATCHES"/ios-*.patch; do [ -e "$p" ] || continue; git apply "$p"; echo "applied $(basename "$p")"; done
# Touch: call-ins, haptics, then touch v2 (GetTouches, touch to mouse), also uncommitted.
for p in "$PATCHES"/touch-*.patch; do [ -e "$p" ] || continue; git apply "$p"; echo "applied $(basename "$p")"; done
# Memory savings for phones (TextureDetail), also uncommitted.
for p in "$PATCHES"/mem-*.patch; do [ -e "$p" ] || continue; git apply "$p"; echo "applied $(basename "$p")"; done
# ASTC textures in DDS files (BAR Mobile Textures), after mem-* whose TextureDetail code it changes.
for p in "$PATCHES"/astc-*.patch; do [ -e "$p" ] || continue; git apply "$p"; echo "applied $(basename "$p")"; done
# Load time: the archive cache written as soon as hashes change, not only at exit.
for p in "$PATCHES"/cache-*.patch; do [ -e "$p" ] || continue; git apply "$p"; echo "applied $(basename "$p")"; done
# Network: the loading heartbeat kept alive through the first in-game frame.
for p in "$PATCHES"/net-*.patch; do [ -e "$p" ] || continue; git apply "$p"; echo "applied $(basename "$p")"; done
# GPU time: model instance data written without ending Zink's render pass (graphics.md).
for p in "$PATCHES"/perf-*.patch; do [ -e "$p" ] || continue; git apply "$p"; echo "applied $(basename "$p")"; done
# Mac replay builds only (SYNCDBG=1): desync hunting switches such as
# SPRING_DUMP_STATE_RANGE (docs/sync.md). Never in the phone builds.
if [ "${SYNCDBG:-0}" = 1 ]; then
  for p in "$PATCHES"/syncdbg-*.patch; do [ -e "$p" ] || continue; git apply "$p"; echo "applied $(basename "$p")"; done
fi
# More than one game per process: infolog closed at the end, state reset between games (docs/building.md).
for p in "$PATCHES"/restart-*.patch; do [ -e "$p" ] || continue; git apply "$p"; echo "applied $(basename "$p")"; done
