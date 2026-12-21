#!/bin/sh
# Builds TDLib's JSON client (libtdjson), Telegram's own client library, into build/tdlib as it always was:
#
#   sh tool/build/build-tdlib.sh mac        build/tdlib/mac/libtdjson.dylib        (Apple silicon)
#   sh tool/build/build-tdlib.sh android    build/tdlib/android/arm64-v8a/libtdjson.so
#
# How it is built is with the other networks' helpers since 2026-12-11 (native/bridges/telegram/build-tdlib.sh, in
# bridges), when Telegram became a plugin like them (Matt: "I'd like to move telegram and signal to bridge
# plugins as well instead of baking them in by default"; "make sure the plugins and bridges are all in their own
# respective monorepos"). This runs that one, with this checkout's build folder.
set -e
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
[ -f "$ROOT/native/bridges/telegram/build-tdlib.sh" ] || { echo "x native/bridges/telegram is not here" >&2; exit 1; }
TDLIB_WORK="$ROOT/build/tdlib" exec sh "$ROOT/native/bridges/telegram/build-tdlib.sh" "$@"
