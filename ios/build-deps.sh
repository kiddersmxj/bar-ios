#!/bin/bash
# Cross-build the engine's libraries for iOS into $BAR_BUILD_ROOT/ios/prefix-$PLAT,
# from the tarballs build-engine.sh unpacked into $BAR_BUILD_ROOT/ios/src.
#   PLAT=sim|dev build-deps.sh [lib...]     (default: all)
# Each library is one step under BAR_WRAP (env.sh).
set -eu
. "$(dirname "$0")/env.sh"
SRC=$IOS/src B=$IOS/deps-build-$PLAT
mkdir -p "$B" "$PREFIX"
if [ "${1:-}" = __step ]; then  # inside the wrap: __step name srcdir cmake-args...
  n=$2 s=$3; shift 3
  cmake -S "$s" -B "$B/$n" "${IOS_CMAKE[@]}" "$@" > "$B/$n.log" 2>&1
  exec ninja -C "$B/$n" install >> "$B/$n.log" 2>&1
fi
one() {  # name srcdir cmake-args...
  rm -rf "$B/$1"
  wrap ios-build "$0" __step "$@" || { echo "[deps] $1 failed, see $B/$1.log"; tail -30 "$B/$1.log"; exit 1; }
  echo "[deps] $1 ok"
}
libs=${*:-zlibpc sdl2 png jpeg curl devil freetype ogg vorbis openal}
for l in $libs; do case $l in
  zlibpc)  # zlib is the SDK's; curl's .pc names it, so pr-downloader's pkg-config needs this
    mkdir -p "$PREFIX/lib/pkgconfig"
    printf 'Name: zlib\nDescription: zlib from the iOS SDK\nVersion: 1.2.12\nLibs: -lz\nCflags:\n' > "$PREFIX/lib/pkgconfig/zlib.pc"
    echo "[deps] zlibpc ok" ;;
  sdl2) one sdl2 "$SRC/SDL2-2.30.12" -DSDL_SHARED=OFF -DSDL_STATIC=ON -DSDL_TEST=OFF ;;
  png) one png "$SRC/libpng-1.6.44" -DPNG_SHARED=OFF -DPNG_STATIC=ON -DPNG_TESTS=OFF -DPNG_TOOLS=OFF -DPNG_FRAMEWORK=OFF ;;
  jpeg) one jpeg "$SRC/libjpeg-turbo-3.0.4" -DENABLE_SHARED=OFF -DENABLE_STATIC=ON -DWITH_SIMD=OFF -DWITH_TURBOJPEG=OFF ;;
  curl) one curl "$SRC/curl-8.11.1" -DBUILD_CURL_EXE=OFF -DBUILD_TESTING=OFF -DBUILD_LIBCURL_DOCS=OFF -DBUILD_MISC_DOCS=OFF -DENABLE_CURL_MANUAL=OFF \
          -DCURL_ENABLE_SSL=OFF -DCURL_USE_LIBPSL=OFF -DCURL_USE_LIBSSH2=OFF -DUSE_LIBIDN2=OFF -DUSE_NGHTTP2=OFF \
          -DCURL_BROTLI=OFF -DCURL_ZSTD=OFF -DCURL_DISABLE_LDAP=ON -DENABLE_UNIX_SOCKETS=OFF ;;
  devil)  # ILU is hard coded SHARED and ILUT needs desktop GL: make ILU static, skip ILUT
    d=$SRC/DevIL-1.8.0/DevIL
    sed -i '' 's/add_library(ILU SHARED/add_library(ILU STATIC/' "$d/src-ILU/CMakeLists.txt"
    sed -i '' 's/^add_subdirectory(src-ILUT)/# &/' "$d/CMakeLists.txt"
    rm -f "$PREFIX"/lib/libILU*.dylib
    one devil "$SRC/DevIL-1.8.0/DevIL" -DIL_NO_TIF=1 -DIL_NO_EXR=1 -DIL_NO_JP2=1 -DIL_NO_MNG=1 -DIL_NO_LCMS=1 -DIL_USE_DXTC_NVIDIA=0 -DIL_USE_DXTC_SQUISH=0 ;;
  freetype) one freetype "$SRC/freetype-2.13.3" -DFT_DISABLE_HARFBUZZ=ON -DFT_DISABLE_BROTLI=ON -DFT_DISABLE_BZIP2=ON -DFT_DISABLE_PNG=ON -DFT_REQUIRE_ZLIB=ON ;;
  ogg) one ogg "$SRC/libogg-1.3.5" -DINSTALL_DOCS=OFF -DBUILD_TESTING=OFF ;;
  vorbis) one vorbis "$SRC/libvorbis-1.3.7" ;;
  openal)  # OpenAL Soft, CoreAudio backend only; no HRTF data, tools or config files
    one openal "$SRC/openal-soft-1.24.3" -DLIBTYPE=STATIC -DALSOFT_REQUIRE_COREAUDIO=ON \
      -DALSOFT_UTILS=OFF -DALSOFT_EXAMPLES=OFF -DALSOFT_TESTS=OFF -DALSOFT_UPDATE_BUILD_VERSION=OFF \
      -DALSOFT_INSTALL_CONFIG=OFF -DALSOFT_INSTALL_HRTF_DATA=OFF -DALSOFT_INSTALL_AMBDEC_PRESETS=OFF -DALSOFT_EMBED_HRTF_DATA=OFF \
      -DALSOFT_BACKEND_PIPEWIRE=OFF -DALSOFT_BACKEND_PULSEAUDIO=OFF -DALSOFT_BACKEND_JACK=OFF -DALSOFT_BACKEND_PORTAUDIO=OFF \
      -DALSOFT_BACKEND_OPENSL=OFF -DALSOFT_BACKEND_OBOE=OFF -DALSOFT_BACKEND_WAVE=OFF ;;
  *) echo "unknown lib $l"; exit 2 ;;
esac; done
