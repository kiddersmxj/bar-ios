#!/bin/bash
# cross-ios.sh dev|sim: write the meson cross file for Mesa on iOS arm64 to stdout.
# Meson system stays darwin (Mesa's Apple code keys on it); subsystem says ios.
plat=${1:-dev}
case $plat in
  dev) sdk=iphoneos; triple=arm64-apple-ios26.0; sub=ios ;;
  sim) sdk=iphonesimulator; triple=arm64-apple-ios26.0-simulator; sub=ios-simulator ;;
  *) echo "dev or sim" >&2; exit 2 ;;
esac
sysroot=$(xcrun --sdk $sdk --show-sdk-path)
cc=$(xcrun --sdk $sdk -f clang); cxx=$(xcrun --sdk $sdk -f clang++)
ar=$(xcrun --sdk $sdk -f ar); strip=$(xcrun --sdk $sdk -f strip)
fl="'-target', '$triple', '-isysroot', '$sysroot'"
cat <<X
[binaries]
c = '$cc'
cpp = '$cxx'
objc = '$cc'
objcpp = '$cxx'
ar = '$ar'
strip = '$strip'
pkg-config = 'false'

[built-in options]
c_args = [$fl]
cpp_args = [$fl]
objc_args = [$fl]
objcpp_args = [$fl]
# zink is compiled as Objective-C on Apple; macOS gets libobjc through
# Foundation, the iOS link does not.
c_link_args = [$fl, '-lobjc']
cpp_link_args = [$fl, '-lobjc']
objc_link_args = [$fl]
objcpp_link_args = [$fl]

[properties]
needs_exe_wrapper = true

[host_machine]
system = 'darwin'
subsystem = '$sub'
kernel = 'xnu'
cpu_family = 'aarch64'
cpu = 'arm64'
endian = 'little'
X
