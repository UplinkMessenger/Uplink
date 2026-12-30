#!/bin/sh
# Builds the Signal helper (native/bridges/signal, on mautrix-signal's signalmeow and Signal's libsignal, AGPL-3.0):
#   build/signal-sidecar/mac/signal-sidecar           Apple silicon
#   build/signal-sidecar/linux/signal-sidecar         Linux x86-64
#   build/signal-sidecar/android/libsignalsidecar.so  the phone's (an executable named as a library, as libgmsidecar.so is)
# libsignal (Rust) is built first from github.com/signalapp/libsignal at the commit mautrix-signal pins, into
# build/signal/libsignal (protoc and cmake are needed; rustup fetches libsignal's own Rust).
#
# Android builds go to build/ unless --ship is given to include them in the APK.
# Usage: tool/build/build-signalsidecar.sh [mac|linux|android] [--ship]
set -e
root=$(cd "$(dirname "$0")/../.." && pwd)
pin=904c8dc8216073b078a5f2f5090e3da8382e6a92   # mautrix-signal main 23093d82 (2026-11-16)'s pkg/libsignalgo/libsignal (v0.106.1)
lib="$root/build/signal/libsignal"
out="$root/build/signal-sidecar"
want=${1:-mac}
if [ ! -d "$lib/.git" ]; then
  git init -q "$lib"
  git -C "$lib" remote add origin https://github.com/signalapp/libsignal
fi
if ! git -C "$lib" cat-file -e "$pin^{commit}" 2>/dev/null; then git -C "$lib" fetch -q --depth 1 origin "$pin"; fi
git -C "$lib" checkout -q --detach "$pin"
flags="-trimpath -ldflags=-s"
rust() { (cd "$lib" && RUSTFLAGS="-Ctarget-feature=-crt-static" RUSTC_WRAPPER="" cargo build -q --locked --target-dir "$lib/target" -p libsignal-ffi --profile=release --target "$1"); }
if [ "$want" = mac ]; then
  rust aarch64-apple-darwin
  mkdir -p "$out/mac"
  (cd "$root/native/bridges/signal" && CGO_ENABLED=1 LIBRARY_PATH="$lib/target/aarch64-apple-darwin/release" GOOS=darwin GOARCH=arm64 go build $flags -o "$out/mac/signal-sidecar" .)
  echo "ok $out/mac/signal-sidecar"
fi
if [ "$want" = linux ]; then
  target=x86_64-unknown-linux-gnu
  rust "$target"
  mkdir -p "$out/linux"
  (cd "$root/native/bridges/signal" && CGO_ENABLED=1 LIBRARY_PATH="$lib/target/$target/release" \
    GOOS=linux GOARCH=amd64 go build -buildvcs=false $flags -o "$out/linux/signal-sidecar" .)
  echo "ok $out/linux/signal-sidecar"
fi
if [ "$want" = android ]; then
  sdk=${ANDROID_HOME:-$HOME/Library/Android/sdk}
  ndk=$(ls -d "$sdk"/ndk/* 2>/dev/null | sort -V | tail -1)
  [ -n "$ndk" ] || { echo "x no Android NDK under $sdk/ndk"; exit 1; }
  tc=$(ls -d "$ndk"/toolchains/llvm/prebuilt/*/bin | head -1)
  (rustup target add aarch64-linux-android --toolchain "$(cat "$lib/rust-toolchain")" >/dev/null 2>&1 || true)
  CC_aarch64_linux_android="$tc/aarch64-linux-android26-clang" CXX_aarch64_linux_android="$tc/aarch64-linux-android26-clang++" \
    AR_aarch64_linux_android="$tc/llvm-ar" CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$tc/aarch64-linux-android26-clang" \
    ANDROID_NDK_HOME="$ndk" rust aarch64-linux-android
  dest="$out/android"
  [ "$2" = --ship ] && dest="$root/android/app/src/main/jniLibs/arm64-v8a"
  mkdir -p "$dest"
  # The C++ library libsignal needs, which a phone does not have, is linked into the helper, so there is one file to
  # fetch: libsignalgo asks for it by the name the NDK gives the shared one, which names the static one here.
  mkdir -p "$out/cxx" && echo 'INPUT(-lc++_static -lc++abi)' > "$out/cxx/libc++.so"
  (cd "$root/native/bridges/signal" && CGO_ENABLED=1 CC="$tc/aarch64-linux-android29-clang" CXX="$tc/aarch64-linux-android29-clang++" \
    CGO_LDFLAGS="-L$out/cxx -L$lib/target/aarch64-linux-android/release" GOOS=android GOARCH=arm64 go build -buildvcs=false $flags -o "$dest/libsignalsidecar.so" .)
  rm -f "$dest/libc++_shared.so"
  echo "ok $dest/libsignalsidecar.so"
fi
