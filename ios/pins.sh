# Every third-party source the iOS engine build uses, at the exact revision, in one
# place. Sourced by build-engine.sh and the scripts it runs. Change a pin here and
# nowhere else; a tarball whose SHA-256 differs stops the fetch.

# Recoil: tomjn's per-release macOS branch (macos/release-2026.09.03), then
# patches/recoil/base/ committed on top and tagged, so the build reports the release.
RECOIL_GIT=https://github.com/tomjn/RecoilEngine.git
RECOIL_COMMIT=70e7a4779a979b16148734c9a1c946a9538e544b
RECOIL_TAG=2026.09.03

MESA_VERSION=26.3.1
MOLTENVK_VERSION=1.4.2

# Python packages for Mesa's build (meson and its generators).
MESA_PY="meson==1.12.1 mako==1.4.3 markupsafe==3.0.4 pyyaml==6.0.4 packaging==26.4"

# Tarballs: file, URL, SHA-256. Each unpacks to a directory named as the file
# without its extension (DevIL to DevIL-1.8.0/DevIL).
PINNED_SOURCES="
SDL2-2.30.12.tar.gz https://github.com/libsdl-org/SDL/releases/download/release-2.30.12/SDL2-2.30.12.tar.gz ac356ea55e8b9dd0b2d1fa27da40ef7e238267ccf9324704850d5d47375b48ea
DevIL-1.8.0.tar.gz https://github.com/DentonW/DevIL/archive/refs/tags/v1.8.0.tar.gz 52129f247b26fcb5554643c9e6bbee75c4b9717735fdbf3c6ebff08cee38ad37
libpng-1.6.44.tar.gz https://github.com/pnggroup/libpng/archive/refs/tags/v1.6.44.tar.gz 0ef5b633d0c65f780c4fced27ff832998e71478c13b45dfb6e94f23a82f64f7c
libjpeg-turbo-3.0.4.tar.gz https://github.com/libjpeg-turbo/libjpeg-turbo/releases/download/3.0.4/libjpeg-turbo-3.0.4.tar.gz 99130559e7d62e8d695f2c0eaeef912c5828d5b84a0537dcb24c9678c9d5b76b
curl-8.11.1.tar.xz https://curl.se/download/curl-8.11.1.tar.xz c7ca7db48b0909743eaef34250da02c19bc61d4f1dcedd6603f109409536ab56
freetype-2.13.3.tar.xz https://download.savannah.gnu.org/releases/freetype/freetype-2.13.3.tar.xz 0550350666d427c74daeb85d5ac7bb353acba5f76956395995311a9c6f063289
libogg-1.3.5.tar.xz https://downloads.xiph.org/releases/ogg/libogg-1.3.5.tar.xz c4d91be36fc8e54deae7575241e03f4211eb102afb3fc0775fbbc1b740016705
libvorbis-1.3.7.tar.xz https://downloads.xiph.org/releases/vorbis/libvorbis-1.3.7.tar.xz b33cc4934322bcbf6efcbacf49e3ca01aadbea4114ec9589d1b1e9d20f72954b
openal-soft-1.24.3.tar.bz2 https://github.com/kcat/openal-soft/releases/download/1.24.3/openal-soft-1.24.3.tar.bz2 cb5e6197a1c0da0edcf2a81024953cc8fa8545c3b9474e48c852af709d587892
mesa-26.3.1.tar.xz https://archive.mesa3d.org/mesa-26.3.1.tar.xz 4e4e438eac7b840a9383988cbb7c08dad8041da544b9319fc26d319fa7348961
MoltenVK-all.tar https://github.com/KhronosGroup/MoltenVK/releases/download/v1.4.2/MoltenVK-all.tar 562a15a29bc358446a56a4091c5f7e08f604184187c1d34f712148b61ef17276
"
