#!/usr/bin/env bash
# Isolate the synthetic microphone and camera flags to this test's Chrome.
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ ${UPLINK_LIVE:-} != 1 ]]; then
  echo 'Use UPLINK_LIVE=1 bash tool/net/live_media.sh to call over official relays.' >&2
  exit 64
fi
export UPLINK_TEST_CHROME="${CHROME_EXECUTABLE:-$(command -v google-chrome || command -v chromium || echo '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome')}"
[[ -x "$UPLINK_TEST_CHROME" ]] || { echo 'Set CHROME_EXECUTABLE to Chrome or Chromium.' >&2; exit 1; }
# Flutter serves the browser test from its suite directory. Keep stdout
# reserved for Flutter's machine events when the fleet runner is listening.
node native/core/web/build.mjs web test/net >&2
wrapper=$(mktemp -d)
trap 'rm -f "$wrapper/chrome"; rmdir "$wrapper"' EXIT
cat > "$wrapper/chrome" <<'EOF'
#!/bin/sh
exec "$UPLINK_TEST_CHROME" --use-fake-device-for-media-stream --use-fake-ui-for-media-stream --autoplay-policy=no-user-gesture-required --mute-audio "$@"
EOF
chmod +x "$wrapper/chrome"
reporter=(-r expanded)
if [[ ${1:-} == --machine ]]; then reporter=(--machine); fi
# Forward the CI deadline to the Flutter runner so it closes its own browser
# and the machine log stream. Leave other Chrome sessions alone.
trap 'kill -TERM "$runner" 2>/dev/null || true' TERM INT
CHROME_EXECUTABLE="$wrapper/chrome" flutter test --no-pub --platform chrome "${reporter[@]}" \
  --dart-define=UPLINK_LIVE=true --dart-define="UPLINK_LIVE_RELAYS=${UPLINK_LIVE_RELAYS:-}" test/net/relay_media_browser_test.dart &
runner=$!
wait "$runner"
