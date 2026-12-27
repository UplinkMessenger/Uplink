#!/usr/bin/env bash
# Run from a checkout with the v0.16.6 tag. Leave both test profiles in the
# printed private directory so a failed round can be inspected and repeated.
set -euo pipefail
umask 077
export UPLINK_LIVE=0
repo=$(cd "$(dirname "$0")/../.." && pwd)
release=b8ed1e53659e009e377bf40643738fb05b76699b
[[ $(git -C "$repo" rev-parse 'v0.16.6^{commit}') == "$release" ]]
work=$(mktemp -d "${TMPDIR:-/tmp}/uplink-upgrade.XXXXXXXX")
echo "Keeping the synthetic recording under $work"
git clone -q --no-recurse-submodules --branch v0.16.6 "$repo" "$work/old"
git clone -q --no-recurse-submodules "$repo" "$work/current"
[[ $(git -C "$work/old" rev-parse HEAD) == "$release" ]]
for version in old current; do
  (cd "$work/$version" && make bootstrap)
done
tests=test/upgrade_v0166
tool="$work/current/tool/upgrade_v0166"
run() {
  flutter test --no-pub -j 2 --reporter expanded "$@"
}
cd "$work/old"
mkdir -p "$tests/helper"
for source in "$tool"/*.dart.in; do
  name=$(basename "$source" .in)
  cp "$source" "$tests/$name"
done
cp "$work/current/$tests/exchange.dart" "$tests/"
cp native/bridges/slack/seal.go "$tests/helper/"
cp "$tool/session.go.in" "$tests/helper/main.go"
(cd "$tests/helper" && GOTOOLCHAIN=local go build -o record seal.go main.go)
run "$tests"/record_*_test.dart
run "$tests/profile_test.dart" "$tests/exchange_test.dart"
git diff --exit-code -- lib
cd "$work/current"
mv "$tests/recording" "$work/reference"
cp -R "$work/old/$tests/recording" "$tests/"
run --dart-define=UPLINK_0166_STAGE=send "$tests"
cd "$work/old"
cp -R "$work/current/build/upgrade_v0166" build/
run --dart-define=UPLINK_0166_STAGE=receive "$tests/exchange_test.dart" "$tests/receive_messages_test.dart"
echo "Recorded and replayed $work/old/$tests/recording"
