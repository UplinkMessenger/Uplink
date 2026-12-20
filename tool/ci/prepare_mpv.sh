#!/usr/bin/env bash
# Stage the same macOS frameworks used by the Flutter dependency. Read its
# exact version and archive digest from the lockfile-resolved plugin.
set -euo pipefail
plugin=$(python3 - <<'PY'
import json, pathlib, urllib.parse
config = pathlib.Path('.dart_tool/package_config.json').resolve()
packages = json.loads(config.read_text())['packages']
uri = next(p['rootUri'] for p in packages if p['name'] == 'media_kit_libs_macos_video')
print(urllib.parse.unquote(urllib.parse.urlparse(urllib.parse.urljoin(config.as_uri(), uri)).path))
PY
)
makefile="$plugin/macos/Makefile"
version=$(awk -F= '/^MPV_XCFRAMEWORKS_VERSION=/{print $2}' "$makefile" | tr -d '\r')
digest=$(awk -F= '/^MPV_XCFRAMEWORKS_SHA256SUM=/{print $2}' "$makefile" | tr -d '\r')
[[ "$version" =~ ^v[0-9.]+$ && "$digest" =~ ^[a-f0-9]{64}$ ]]
stage=build/qa/player
mkdir -p "$stage/Frameworks"
archive="$plugin/macos/.cache/xcframeworks/libmpv-xcframeworks-$version-macos-universal.tar.gz"
if [[ ! -s "$archive" ]]; then
  archive="$stage/libmpv.tar.gz"
  curl -fsSL "https://github.com/media-kit/libmpv-darwin-build/releases/download/$version/libmpv-xcframeworks_${version}_macos-universal-video-default.tar.gz" -o "$archive"
fi
printf '%s  %s\n' "$digest" "$archive" | shasum -a 256 -c -
tar -xzf "$archive" --strip-components 1 -C "$stage/Frameworks"
test -s "$stage/Frameworks/Mpv.xcframework/macos-arm64_x86_64/Mpv.framework/Versions/A/Mpv"
# Xcode signs these when bundling the app. Sign only the extracted test
# copies locally so the arm64 test process can load them without Xcode.
for framework in "$stage"/Frameworks/*.xcframework/macos-arm64_x86_64/*.framework; do
  codesign --force --sign - --timestamp=none "$framework"
done
