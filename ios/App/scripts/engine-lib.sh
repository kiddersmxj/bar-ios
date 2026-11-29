#!/bin/bash
# Turn an iOS spring-headless build tree into something the app links.
#   PLAT=sim|dev engine-lib.sh
# Reads ~/build/bar/ios/build-$PLAT (engine.sh must have built it) and writes
#   ~/build/bar/ios/app-engine-$PLAT/libbar-engine-objs.a  the executable's own objects,
#                                                         main renamed to bar_engine_main
#   ~/build/bar/ios/app-engine-$PLAT/res/                 base content and LuaUI files
#   ~/build/bar/ios/app-engine-$PLAT/link.args            linker arguments, one per line
# The static libraries stay in the build tree; link.args names them in place.
set -eu
PLAT=${PLAT:-sim}
case $PLAT in sim|dev) ;; *) echo "PLAT must be sim or dev" >&2; exit 2 ;; esac
IOS=$HOME/build/bar/ios
B=$IOS/build-$PLAT
E=$IOS/engine-$PLAT
OUT=$IOS/app-engine-$PLAT
[ -f "$B/build.ninja" ] || { echo "no build tree at $B" >&2; exit 1; }
rm -rf "$OUT"; mkdir -p "$OUT/obj" "$OUT/res"

# The link edge of spring-headless: its inputs and LINK_LIBRARIES.
edge=$(awk '/^build spring-headless:/{p=1} p{print} p&&/^$/{exit}' "$B/build.ninja")
objs=$(printf '%s\n' "$edge" | head -1 | tr ' ' '\n' | grep 'engine-headless.dir/.*\.o$')
libs=$(printf '%s\n' "$edge" | grep '^ *LINK_LIBRARIES = ' | sed 's/^ *LINK_LIBRARIES = //')
lflags=$(printf '%s\n' "$edge" | grep '^ *LINK_FLAGS = ' | sed 's/^ *LINK_FLAGS = //')
[ -n "$objs" ] && [ -n "$libs" ] || { echo "could not read the spring-headless link edge" >&2; exit 1; }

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

# Linker arguments: force-load the objects (static initialisers register config vars
# and classes that nothing references), then the libraries as CMake ordered them.
{
  echo "-Wl,-force_load,$OUT/libbar-engine-objs.a"
  for a in $lflags $libs; do
    case $a in
      -Wl,-search_paths_first|-Wl,-headerpad_max_install_names) ;;
      /*|-*) echo "$a" ;;
      *) echo "$B/$a" ;;
    esac
  done
} > "$OUT/link.args"

# Everything the portable install puts next to the binary, minus the binary itself.
( cd "$E" && tar cf - --exclude spring-headless --exclude libunitsync.dylib --exclude examples --exclude share . ) | ( cd "$OUT/res" && tar xf - )
echo "[engine-lib] $PLAT: $(du -sh "$OUT/libbar-engine-objs.a" | cut -f1) objects, $(wc -l < "$OUT/link.args") link args, res $(du -sh "$OUT/res" | cut -f1)"
