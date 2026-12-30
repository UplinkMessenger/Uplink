#!/bin/sh
# Builds the WhatsApp helper (AGPL-3.0-only, on whatsmeow, MPL-2.0):
#   build/whatsapp-sidecar/mac/whatsapp-sidecar             Apple silicon
#   build/whatsapp-sidecar/linux/whatsapp-sidecar           Linux x86-64
#   build/whatsapp-sidecar/android/libwhatsappsidecar.so    the phone's (an executable named as a library, as libsignalsidecar.so is)
# whatsmeow is pure Go; only SQLite (mattn/go-sqlite3) is C, built by cgo with the system compiler on a Mac or Linux and the
# NDK's clang for the phone. It uses the Go libsignal module and needs no Rust or C++ library.
#
# Android builds go to build/ unless --ship is given to include them in the APK.
# Usage: tool/build/build-whatsappsidecar.sh [mac|linux|android] [--ship]
set -e
root=$(cd "$(dirname "$0")/../.." && pwd)
out="$root/build/whatsapp-sidecar"
want=${1:-mac}
flags="-trimpath -ldflags=-s"
if [ "$want" = mac ]; then
  mkdir -p "$out/mac"
  (cd "$root/native/bridges/whatsapp" && CGO_ENABLED=1 GOOS=darwin GOARCH=arm64 go build $flags -o "$out/mac/whatsapp-sidecar" .)
  echo "ok $out/mac/whatsapp-sidecar"
fi
if [ "$want" = linux ]; then
  mkdir -p "$out/linux"
  (cd "$root/native/bridges/whatsapp" && CGO_ENABLED=1 GOOS=linux GOARCH=amd64 go build -buildvcs=false $flags -o "$out/linux/whatsapp-sidecar" .)
  echo "ok $out/linux/whatsapp-sidecar"
fi
if [ "$want" = android ]; then
  sdk=${ANDROID_HOME:-$HOME/Library/Android/sdk}
  ndk=$(ls -d "$sdk"/ndk/* 2>/dev/null | sort -V | tail -1)
  [ -n "$ndk" ] || { echo "x no Android NDK under $sdk/ndk"; exit 1; }
  tc=$(ls -d "$ndk"/toolchains/llvm/prebuilt/*/bin | head -1)
  dest="$out/android"
  [ "$2" = --ship ] && dest="$root/android/app/src/main/jniLibs/arm64-v8a"
  mkdir -p "$dest"
  (cd "$root/native/bridges/whatsapp" && CGO_ENABLED=1 CC="$tc/aarch64-linux-android29-clang" CXX="$tc/aarch64-linux-android29-clang++" \
    GOOS=android GOARCH=arm64 go build -buildvcs=false $flags -o "$dest/libwhatsappsidecar.so" .)
  echo "ok $dest/libwhatsappsidecar.so"
fi
