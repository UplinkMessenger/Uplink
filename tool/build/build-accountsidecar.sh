#!/bin/sh
# Builds an account helper (native/bridges/messenger, native/bridges/instagram or native/bridges/linkedin; native/bridges/ACCOUNT_HELPERS.md):
#   build/<name>-sidecar/mac/<name>-sidecar                Apple silicon
#   build/<name>-sidecar/mac-x64/<name>-sidecar            Intel Mac
#   build/<name>-sidecar/linux/<name>-sidecar              x86-64
#   build/<name>-sidecar/windows/<name>-sidecar.exe        x86-64
#   build/<name>-sidecar/android/lib<name>sidecar.so       the phone's (an executable named as a library, as
#                                                          libwhatsappsidecar.so is)
# They are Go alone on a computer (CGO off: nothing of the system's to link, so one Mac builds all three computers').
# The phone's is built with the NDK's clang and CGO on even where the helper has no C: without it Go resolves names
# by /etc/resolv.conf, which Android does not have, and nothing would connect.
#
# `android --ship` puts the phone's into android/.../jniLibs, which packs it into the APK; without it, build/.
# Usage: tool/build/build-accountsidecar.sh <messenger|instagram|linkedin|discord|twitter|slack> [mac|mac-x64|linux|windows|android] [--ship]
set -e
name=${1:-}
case "$name" in messenger|instagram|linkedin|discord|twitter|slack) ;; *) echo "usage: tool/build/build-accountsidecar.sh <messenger|instagram|linkedin|discord|twitter|slack> [mac|mac-x64|linux|windows|android] [--ship]" >&2; exit 2 ;; esac
want=${2:-mac}
root=$(cd "$(dirname "$0")/../.." && pwd)
src="$root/native/bridges/$name"
out="$root/build/$name-sidecar"
flags="-trimpath -ldflags=-s"
[ -d "$src" ] || { echo "x no $src"; exit 1; }
# mautrix-meta reads JSON with Go's newer package, which Go 1.26 has only where it is asked for.
case "$name" in messenger|instagram) export GOEXPERIMENT=jsonv2 ;; esac
case "$want" in
  mac|mac-x64)
    arch=arm64
    if [ "$want" = mac-x64 ]; then arch=amd64; fi
    mkdir -p "$out/$want"
    (cd "$src" && CGO_ENABLED=0 GOOS=darwin GOARCH=$arch go build $flags -o "$out/$want/$name-sidecar" .)
    echo "ok $out/$want/$name-sidecar"
    ;;
  linux)
    mkdir -p "$out/linux"
    (cd "$src" && CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build $flags -o "$out/linux/$name-sidecar" .)
    echo "ok $out/linux/$name-sidecar"
    ;;
  windows)
    mkdir -p "$out/windows"
    (cd "$src" && CGO_ENABLED=0 GOOS=windows GOARCH=amd64 go build $flags -o "$out/windows/$name-sidecar.exe" .)
    echo "ok $out/windows/$name-sidecar.exe"
    ;;
  android)
    # -buildvcs=false: the commit stays out of the file, so a phone fetches it again only when its source changed.
    # -checklinkname=0: on Android, pion's WebRTC (the Discord helper's voice) lists the phone's network interfaces
    # through github.com/wlynxg/anet, which reaches net's own interface cache by go:linkname, and Go refuses that link
    # unless told (0.13.68's first Android build stopped on "invalid reference to net.zoneCache").
    sdk=${ANDROID_HOME:-$HOME/Library/Android/sdk}
    ndk=$(ls -d "$sdk"/ndk/* 2>/dev/null | sort -V | tail -1)
    [ -n "$ndk" ] || { echo "x no Android NDK under $sdk/ndk"; exit 1; }
    tc=$(ls -d "$ndk"/toolchains/llvm/prebuilt/*/bin | head -1)
    dest="$out/android"
    [ "${3:-}" = --ship ] && dest="$root/apps/uplink/android/app/src/main/jniLibs/arm64-v8a"
    mkdir -p "$dest"
    (cd "$src" && CGO_ENABLED=1 CC="$tc/aarch64-linux-android29-clang" CXX="$tc/aarch64-linux-android29-clang++" \
      GOOS=android GOARCH=arm64 go build -buildvcs=false -trimpath "-ldflags=-s -checklinkname=0" -o "$dest/lib${name}sidecar.so" .)
    echo "ok $dest/lib${name}sidecar.so"
    ;;
  *) echo "x unknown target $want" >&2; exit 2 ;;
esac
