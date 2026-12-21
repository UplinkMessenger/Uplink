#!/bin/sh
# Release libraries. Linux and Windows use the uplink-rust workflow action.
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root/native/uplink-update"
export CARGO_TARGET_DIR="$PWD/target"
case "${1:-}" in
  android)
    target=aarch64-linux-android
    rustup target add "$target"
    sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-"$HOME/Library/Android/sdk"}}
    ndk=${ANDROID_NDK_HOME:-"$sdk/ndk/28.2.13676358"}
    set -- "$ndk"/toolchains/llvm/prebuilt/*/bin
    tools=$1
    export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$tools/aarch64-linux-android29-clang"
    cargo rustc --release --locked --lib --features android-jni --target "$target" -- \
      -C link-arg=-Wl,-z,max-page-size=16384 -C link-arg=-Wl,-soname,libuplink_update.so
    dir="$root/build/uplink-update/android/arm64-v8a"
    mkdir -p "$dir"
    "$tools/llvm-strip" --strip-unneeded -o "$dir/libuplink_update.so" "target/$target/release/libuplink_update.so"
    "$tools/llvm-readelf" --dyn-syms -W "$dir/libuplink_update.so" | grep -q ' Java_com_infamousvague_ghostmessaging_UpdateChunks_nativeStage$'
    ;;
  mac)
    rustup target add aarch64-apple-darwin x86_64-apple-darwin
    export MACOSX_DEPLOYMENT_TARGET=12.0 CARGO_PROFILE_RELEASE_STRIP=false
    for target in aarch64-apple-darwin x86_64-apple-darwin; do
      cargo rustc --release --locked --lib --target "$target" -- \
        -C link-arg=-Wl,-install_name,@rpath/libuplink_update.dylib -C link-arg=-Wl,-x
    done
    dir="$root/build/uplink-update/mac"
    mkdir -p "$dir"
    lipo -create target/aarch64-apple-darwin/release/libuplink_update.dylib \
      target/x86_64-apple-darwin/release/libuplink_update.dylib -output "$dir/libuplink_update.dylib"
    codesign --force --sign - "$dir/libuplink_update.dylib"
    ;;
  *) echo 'usage: sh tool/build/build-update.sh android|mac' >&2; exit 2 ;;
esac
