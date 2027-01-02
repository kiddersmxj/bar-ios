#!/bin/bash
# Turn an iOS engine build tree into something the app links.
#   PLAT=sim|dev [GFX=1] [ETAG=-name] engine-lib.sh
# Reads $BAR_BUILD_ROOT/ios/build-$PLAT, or build-gfx-$PLAT for the graphical engine
# (engine.sh must have built it), and writes to app-engine-$PLAT (app-engine-gfx-$PLAT):
#   libbar-engine-objs.a  the executable's own objects, main renamed to bar_engine_main
#   res/                  base content and LuaUI files
#   link.args             linker arguments, one per line
# The static libraries stay in the build tree; link.args names them in place.
# GFX=1 also writes libSDL2-bar.a (SDL with the calls BarDisplay.m replaces renamed
# to BARSDL_*) and adds Mesa (ios/mesa/static.sh) and the static MoltenVK, in a copy
# with its two proc address calls renamed to BARVK_* (the GPU gate in BarDisplay.m).
set -eu
PLAT=${PLAT:-sim}
case $PLAT in sim|dev) ;; *) echo "PLAT must be sim or dev" >&2; exit 2 ;; esac
. "$(dirname "$0")/conf.sh"
IOS=$BAR_BUILD_ROOT/ios
if [ "${GFX:-0}" = 1 ]; then
  # ETAG picks an engine tree of one's own (engine.sh): build-gfx$ETAG-$PLAT and so on.
  T=${ETAG:-}
  B=$IOS/build-gfx$T-$PLAT E=$IOS/engine-gfx$T-$PLAT OUT=$IOS/app-engine-gfx$T-$PLAT EXE=spring DIR=engine-legacy.dir
else
  B=$IOS/build-$PLAT E=$IOS/engine-$PLAT OUT=$IOS/app-engine-$PLAT EXE=spring-headless DIR=engine-headless.dir
fi
[ -f "$B/build.ninja" ] || { echo "no build tree at $B" >&2; exit 1; }
rm -rf "$OUT"; mkdir -p "$OUT/obj" "$OUT/res"

# The executable's link edge: its inputs and LINK_LIBRARIES.
edge=$(awk -v t="build $EXE:" 'index($0, t) == 1 {p=1} p{print} p&&/^$/{exit}' "$B/build.ninja")
objs=$(printf '%s\n' "$edge" | head -1 | tr ' ' '\n' | grep "$DIR/.*\\.o\$")
libs=$(printf '%s\n' "$edge" | grep '^ *LINK_LIBRARIES = ' | sed 's/^ *LINK_LIBRARIES = //')
lflags=$(printf '%s\n' "$edge" | grep '^ *LINK_FLAGS = ' | sed 's/^ *LINK_FLAGS = //')
[ -n "$objs" ] && [ -n "$libs" ] || { echo "could not read the $EXE link edge" >&2; exit 1; }

# Objects get unique names (several share a basename) and go into one archive.
i=0
for o in $objs; do
  i=$((i + 1))
  cp "$B/$o" "$OUT/obj/$(printf %04d $i)-$(basename "$o")"
done
main=$(ls "$OUT"/obj/*-Main.cpp.o)
/opt/homebrew/opt/llvm/bin/llvm-objcopy --redefine-sym _main=_bar_engine_main "$main"
nm "$main" | grep -q ' T _bar_engine_main$' || { echo "main was not renamed" >&2; exit 1; }
libtool -static -no_warning_for_no_symbols -o "$OUT/libbar-engine-objs.a" "$OUT"/obj/*.o
rm -rf "$OUT/obj"

# SDL calls the graphical app replaces (BarDisplay.m), renamed in a copy of libSDL2.a.
SDL_SWAP=
if [ "${GFX:-0}" = 1 ]; then
  ren=()
  for f in SDL_CreateWindow SDL_SetWindowFullscreen SDL_SetWindowSize SDL_SetWindowPosition \
           SDL_GetWindowSize SDL_GetWindowPosition \
           SDL_GetDisplayBounds SDL_GetDisplayUsableBounds SDL_GetDesktopDisplayMode SDL_GetCurrentDisplayMode \
           SDL_GL_LoadLibrary SDL_GL_UnloadLibrary SDL_GL_SetAttribute SDL_GL_GetAttribute \
           SDL_GL_CreateContext SDL_GL_MakeCurrent SDL_GL_DeleteContext SDL_GL_GetCurrentContext \
           SDL_GL_GetCurrentWindow SDL_GL_GetProcAddress SDL_GL_SetSwapInterval SDL_GL_GetSwapInterval \
           SDL_GL_GetDrawableSize SDL_GL_SwapWindow; do
    ren+=(--redefine-sym "_$f=_BARSDL_$f")
  done
  SDL_SWAP=$IOS/prefix-$PLAT/lib/libSDL2.a
  /opt/homebrew/opt/llvm/bin/llvm-objcopy "${ren[@]}" "$SDL_SWAP" "$OUT/libSDL2-bar.a"
  nm "$OUT/libSDL2-bar.a" 2>/dev/null | grep -q ' T _BARSDL_SDL_GL_SwapWindow$' || { echo "SDL rename failed" >&2; exit 1; }
  MVK=$BAR_BUILD_ROOT/dl-moltenvk/MoltenVK/MoltenVK/static/MoltenVK.xcframework
  MVK=$MVK/$([ "$PLAT" = sim ] && echo ios-arm64-simulator || echo ios-arm64)/libMoltenVK.a
  # MESA_LIB links a Mesa archive of one's own (a patched Mesa under test).
  MESA=${MESA_LIB:-$BAR_BUILD_ROOT/ios-mesa-$PLAT/lib/libbar-mesa.a}
  [ -f "$MVK" ] && [ -f "$MESA" ] || { echo "need $MVK and $MESA (ios/mesa/static.sh)" >&2; exit 1; }
  # Zink's two ways into Vulkan, renamed BARVK_* in a copy of MoltenVK: BarDisplay.m
  # wraps them, so every queue submit and present passes its background GPU gate.
  /opt/homebrew/opt/llvm/bin/llvm-objcopy --redefine-sym _vkGetInstanceProcAddr=_BARVK_vkGetInstanceProcAddr \
    --redefine-sym _vkGetDeviceProcAddr=_BARVK_vkGetDeviceProcAddr "$MVK" "$OUT/libMoltenVK-bar.a"
  for f in vkGetInstanceProcAddr vkGetDeviceProcAddr; do
    nm "$OUT/libMoltenVK-bar.a" 2>/dev/null | grep -q " T _BARVK_$f\$" || { echo "MoltenVK rename of $f failed" >&2; exit 1; }
  done
  MVK=$OUT/libMoltenVK-bar.a
fi

# Linker arguments: force-load the objects (static initialisers register config vars
# and classes that nothing references), then the libraries as CMake ordered them.
{
  echo "-Wl,-force_load,$OUT/libbar-engine-objs.a"
  prev=
  for a in $lflags $libs; do
    case $prev:$a in
      -framework:*) echo "$a" ;;   # a framework name, not a file in the build tree
      *:-Wl,-search_paths_first|*:-Wl,-headerpad_max_install_names) ;;
      *:"$SDL_SWAP") echo "$OUT/libSDL2-bar.a" ;;
      *:/*|*:-*) echo "$a" ;;
      *) echo "$B/$a" ;;
    esac
    prev=$a
  done
  if [ "${GFX:-0}" = 1 ]; then
    echo "$MESA"
    echo "$MVK"
    # Zink takes vkGetInstanceProcAddr directly (Mesa ios-gfx-0001): BarDisplay.m's.
    echo "-Wl,-u,_vkGetInstanceProcAddr"
    for fw in Metal IOSurface QuartzCore UIKit Foundation CoreGraphics; do echo "-framework"; echo "$fw"; done
    echo "-lz"
  fi
} > "$OUT/link.args"

# Everything the portable install puts next to the binary, minus the binary itself.
# The binary by deleting it after: a tar exclude of "spring" also drops base/spring/,
# which holds bitmaps.sdz ("Dependent archive spring bitmaps not found").
( cd "$E" && tar cf - --exclude libunitsync.dylib --exclude examples --exclude share . ) | ( cd "$OUT/res" && tar xf - )
rm -f "$OUT/res/spring" "$OUT/res/spring-headless"
echo "[engine-lib] $PLAT: $(du -sh "$OUT/libbar-engine-objs.a" | cut -f1) objects, $(wc -l < "$OUT/link.args") link args, res $(du -sh "$OUT/res" | cut -f1)"
