#!/bin/sh
# Build the release bundle with the same verified chat helpers for the .deb and the tarball.
set -eu
cd "$(dirname "$0")/../.."
node tool/release/release-helpers.mjs --linux-bundle
flutter build linux --release --dart-define-from-file=build/linux-helpers/defines.json "$@"
cp -R build/linux-helpers/helpers build/linux/x64/release/bundle/data/
