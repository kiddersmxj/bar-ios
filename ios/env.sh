# Sourced by the iOS build scripts on mac-host.
#   PLAT=sim  iOS Simulator arm64 (runs on the Mac)
#   PLAT=dev  iPhone arm64
export PATH=/opt/homebrew/bin:$PATH
IOS=$HOME/build/bar/ios
PLAT=${PLAT:-sim}
case $PLAT in
  sim) SYSROOT=iphonesimulator ;;
  dev) SYSROOT=iphoneos ;;
  *) echo "PLAT must be sim or dev" >&2; exit 2 ;;
esac
PREFIX=$IOS/prefix-$PLAT
# Keep Homebrew's macOS libraries out of every search: only the SDK and our prefix.
export PKG_CONFIG_LIBDIR=$PREFIX/lib/pkgconfig PKG_CONFIG_PATH=
IOS_CMAKE=(
  -G Ninja
  -DCMAKE_SYSTEM_NAME=iOS
  -DCMAKE_OSX_SYSROOT=$SYSROOT
  -DCMAKE_OSX_ARCHITECTURES=arm64
  -DCMAKE_SYSTEM_PROCESSOR=aarch64
  -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0
  -DCMAKE_INSTALL_PREFIX=$PREFIX
  -DCMAKE_PREFIX_PATH=$PREFIX
  -DCMAKE_FIND_ROOT_PATH=$PREFIX
  -DCMAKE_IGNORE_PREFIX_PATH=/opt/homebrew\;/usr/local
  -DCMAKE_MAXIMUM_RECURSION_DEPTH=2000
  -DBUILD_SHARED_LIBS=OFF
  -DCMAKE_MACOSX_BUNDLE=OFF
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5
  -DCMAKE_BUILD_TYPE=Release
)
lease() { $BAR_WRAP ios-build -- "$@"; }
