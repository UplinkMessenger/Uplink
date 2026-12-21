#!/usr/bin/env bash
# Build exactly the same framework as the app and ad-hoc sign only the test copy.
set -euo pipefail
stage=build/qa/player/Frameworks
python3 ../../native/media/prepare.py macos --output "$stage"
framework="$stage/Mpv.xcframework/macos-arm64_x86_64/Mpv.framework"
test -s "$framework/Versions/A/Mpv"
codesign --force --sign - --timestamp=none "$framework"
codesign --verify "$framework"
