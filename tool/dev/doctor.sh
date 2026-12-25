#!/usr/bin/env bash
# Says what this computer lacks for building the app, and fails unless Flutter is the version CI pins in
# .github/workflows/pr-ci.yml. Use it as make doctor.
set -euo pipefail

pin() {
  awk -F"'" -v name="$1:" '$1 ~ name { print $2; exit }' .github/workflows/pr-ci.yml
}

expected=$(pin FLUTTER_VERSION)
echo "CI uses Flutter $expected for the app and Dart $(pin DART_VERSION) for standalone packages."
for tool in flutter dart node cargo clang cmake ninja pkg-config; do
  printf '%-12s %s\n' "$tool" "$(command -v "$tool" || echo missing)"
done
if [[ ! -d docs/plugins/examples ]]; then
  echo 'Plugin examples absent. make examples fetches them, and make test does so itself.'
fi
if [[ ! -f website/public/index.html ]]; then
  echo 'No website/ here, so the tests in test/site are skipped. make website clones it.'
fi
if [[ ! -f packages/uplink_crypto/pubspec.yaml ]]; then
  echo 'The parts pinned from their own repositories are absent. make bootstrap fetches them.'
fi
actual=$(flutter --version --machine | sed -n 's/^ *"frameworkVersion": *"\([^"]*\)".*/\1/p')
if [[ -z "$expected" || "$actual" != "$expected" ]]; then
  echo "Found Flutter $actual. Select Flutter $expected before bootstrapping." >&2
  exit 1
fi
# Without the pinned parts there is nothing to resolve yet.
if [[ -f packages/uplink_crypto/pubspec.yaml ]]; then
  flutter pub get --dry-run --enforce-lockfile
fi
