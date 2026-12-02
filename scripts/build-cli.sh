#!/bin/zsh
set -eu
root=${0:A:h:h}
build=${CABLEDROP_BUILD_DIR:-"$root/mac/.build"}
mkdir -p "$build"
export CLANG_MODULE_CACHE_PATH="$build/clang-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$build/swift-cache"
exec xcrun swift build --package-path "$root/mac" --scratch-path "$build" \
  --cache-path "$build/cache" --config-path "$build/config" --security-path "$build/security" \
  --manifest-cache local --disable-dependency-cache --disable-automatic-resolution -c release "$@"
