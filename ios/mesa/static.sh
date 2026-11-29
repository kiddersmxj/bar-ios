#!/bin/bash
# static.sh dev|sim: pack Mesa's EGL and gallium (zink) into one static library for
# the app, from the iOS build tree. Mesa only links them as dylibs; the app links
# everything statically, with MoltenVK, so zink finds the driver in the program.
# Reads the link edges of libgallium and libEGL in build.ninja; the dylib links
# themselves are not needed and may fail.
#   ~/build/bar/ios-mesa-$plat/lib/libbar-mesa.a
#   ~/build/bar/ios-mesa-$plat/include/   EGL and KHR headers
set -eu
plat=${1:-dev}
B=~/build/bar/ios-mesa-build-$plat
OUT=~/build/bar/ios-mesa-$plat
cd "$B"
edge() { awk -v t="build $1:" 'index($0, t) == 1 {p=1} p {print} p && /^$/ {exit}' build.ninja; }
ins=$( { edge src/gallium/targets/dri/libgallium-26.3.1.dylib; edge src/egl/libEGL.1.dylib; } |
  tr ' ' '\n' | grep -E '\.(o|a)$' | grep -v '^-' | awk '!seen[$0]++')
for f in $ins; do [ -f "$f" ] || { echo "missing $f (build first)" >&2; exit 1; }; done
mkdir -p "$OUT/lib" "$OUT/include"
rm -f "$OUT/lib/libbar-mesa.a"
libtool -static -no_warning_for_no_symbols -o "$OUT/lib/libbar-mesa.a" $ins 2>&1 | grep -v 'same member name' || true
cp -R ~/build/bar/mesa-26.3.1/include/EGL ~/build/bar/mesa-26.3.1/include/KHR "$OUT/include/"
nm -g "$OUT/lib/libbar-mesa.a" 2>/dev/null | grep -q ' T _eglGetProcAddress$' || { echo "no eglGetProcAddress in the archive" >&2; exit 1; }
echo "[mesa-static] $plat: $(echo $ins | wc -w | tr -d ' ') inputs, $(du -sh "$OUT/lib/libbar-mesa.a" | cut -f1)"
