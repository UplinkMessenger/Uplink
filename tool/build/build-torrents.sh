#!/bin/sh
# The torrent client is a separate desktop process. It is never linked into
# the core, the browser, the phone or a downloaded plugin.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
cd "$root/native/torrents"
export CARGO_TARGET_DIR="$PWD/target"
case "${1:-}" in
  mac)
    export MACOSX_DEPLOYMENT_TARGET=12.0
    # Stripping host proc macros on macOS can hide rustversion from build
    # scripts. Keep their metadata and still strip the shipped worker.
    for arch in aarch64 x86_64; do
      cargo --config 'profile.release.build-override.strip="none"' \
        build --locked --release --target "$arch-apple-darwin"
    done
    mkdir -p "$root/build/torrents/mac"
    lipo -create target/aarch64-apple-darwin/release/uplink-torrents \
      target/x86_64-apple-darwin/release/uplink-torrents \
      -output "$root/build/torrents/mac/uplink-torrents"
    ;;
  linux)
    cargo build --locked --release
    install -m 755 target/release/uplink-torrents "$root/build/linux/x64/release/bundle/uplink-torrents"
    install -m 644 LICENSE-rqbit "$root/build/linux/x64/release/bundle/uplink-torrents-LICENSE.txt"
    ;;
  *) echo 'Usage: build-torrents.sh mac|linux' >&2; exit 1;;
esac
