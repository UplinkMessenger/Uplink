#!/usr/bin/env bash
# Runs the explicitly isolated debug entry point, with a fresh private profile
# and a local Anvil child. Stop the local node when the preview window exits.
set -euo pipefail
cd "$(dirname "$0")/../.."
contracts="${UPLINK_CONTRACTS_DIR:-../collectibles-contracts}"
run="$(mktemp -d /private/tmp/uplink-names-XXXXXX)"
echo "Preview files: $run"
mkdir -m 700 "$run/profile"
if [[ ${1:-} != --built ]]; then
  flutter build macos --debug --no-pub -t tool/dev/collectible_preview.dart \
    --dart-define=GHOST_DESK_UPDATES=off --dart-define=GHOST_DESK_KEYCHAIN=false
fi
python3 "$contracts/tool/local_collectibles.py" --local-admin --json-out "$run/chain.json" >"$run/chain.log" 2>&1 &
node=$!
cleanup() {
  kill -TERM "$node" 2>/dev/null || true
  wait "$node" 2>/dev/null || true
}
trap cleanup EXIT
for _ in {1..300}; do
  if ! kill -0 "$node" 2>/dev/null; then
    cat "$run/chain.log" >&2
    exit 1
  fi
  [[ -s "$run/chain.json" ]] && break
  sleep .2
done
[[ -s "$run/chain.json" ]] || { echo 'The local chain did not start.' >&2; exit 1; }
GHOST_DESK_UPDATES=off GHOST_DESK_BONJOUR=off GHOST_DESK_PEERS='' \
  GHOST_DESK_DIR="$run/profile" UPLINK_LOCAL_NAMES="$run/chain.json" \
  ./build/macos/Build/Products/Debug/Uplink.app/Contents/MacOS/Uplink >"$run/preview.log" 2>&1
