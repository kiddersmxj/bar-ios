# Sourced by the iOS build scripts, on an Apple Silicon Mac with Xcode.
#   PLAT=sim  iOS Simulator arm64 (runs on the Mac)
#   PLAT=dev  iPhone arm64
# Settings come from the environment, else from local.conf at the repo root:
#   BAR_BUILD_ROOT  where every third-party tree and build output goes (default $HOME/build/bar)
#   BAR_WRAP        command heavy steps run under, as BAR_WRAP KIND -- COMMAND...; empty runs them directly
IOS_SCRIPTS=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
BAR_REPO=$(cd "$IOS_SCRIPTS/.." && pwd)
# bar_conf KEY: the key's value in local.conf, with a leading ~ or $HOME expanded.
bar_conf() {
  local v
  [ -f "$BAR_REPO/local.conf" ] || return 0
  v=$(sed -n "s/^$1=//p" "$BAR_REPO/local.conf" | tail -1)
  v=${v/#\~/$HOME}; v=${v//\$HOME/$HOME}; v=${v//\$\{HOME\}/$HOME}
  printf '%s' "$v"
}
[ -n "${BAR_BUILD_ROOT:-}" ] || BAR_BUILD_ROOT=$(bar_conf BAR_BUILD_ROOT)
BAR_BUILD_ROOT=${BAR_BUILD_ROOT:-$HOME/build/bar}
[ "${BAR_WRAP+set}" = set ] || BAR_WRAP=$(bar_conf BAR_WRAP)
[ -n "${BAR_BUNDLE_ID:-}" ] || BAR_BUNDLE_ID=$(bar_conf BAR_BUNDLE_ID)
BAR_BUNDLE_ID=${BAR_BUNDLE_ID:-com.example.bar}
export BAR_BUILD_ROOT BAR_WRAP BAR_BUNDLE_ID
# wrap KIND COMMAND...: run a heavy step, under BAR_WRAP when it is set. Wrap once: the
# command runs with BAR_WRAPPED=1, and inside a wrapped step wrap runs it directly.
wrap() {
  local kind=$1; shift
  if [ -n "$BAR_WRAP" ] && [ -z "${BAR_WRAPPED:-}" ]; then $BAR_WRAP "$kind" -- env BAR_WRAPPED=1 "$@"; else "$@"; fi
}
. "$IOS_SCRIPTS/pins.sh"
# Homebrew's tools first (cmake, ninja, pkg-config).
[ -d /opt/homebrew/bin ] && export PATH=/opt/homebrew/bin:$PATH
IOS=$BAR_BUILD_ROOT/ios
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
