#!/bin/sh
# Universal library for opt-in macOS message search builds.
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root/native/uplink_compute"
export CARGO_TARGET_DIR="$PWD/target" MACOSX_DEPLOYMENT_TARGET=12.0 CARGO_PROFILE_RELEASE_STRIP=false
rustup target add aarch64-apple-darwin x86_64-apple-darwin
for target in aarch64-apple-darwin x86_64-apple-darwin; do
  cargo rustc --release --locked --lib --target "$target" -- \
    -C link-arg=-Wl,-install_name,@rpath/libuplink_compute.dylib
done
dir="$root/build/uplink-compute/mac"
mkdir -p "$dir"
lipo -create target/aarch64-apple-darwin/release/libuplink_compute.dylib \
  target/x86_64-apple-darwin/release/libuplink_compute.dylib -output "$dir/libuplink_compute.dylib"
codesign --force --sign - "$dir/libuplink_compute.dylib"
# A valid signature alone does not guarantee that dyld accepts the linked image.
python3 -c 'import ctypes, sys
lib = ctypes.CDLL(sys.argv[1])
for op in ("load", "find", "cancel", "drop"):
    getattr(lib, "uplink_search_v1_" + op)' "$dir/libuplink_compute.dylib"
