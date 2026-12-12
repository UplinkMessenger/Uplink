#!/usr/bin/env bash
# The commit of Uplink this copy of it was made from, as UplinkMessenger/Uplink has it, or nothing where that can't be
# told (a release reaches glyph before it is public). glyph's own commit doesn't say: "Uplink 0.13.62". So the app's code
# is looked for by its hash: git's name for messaging/lib here is the name of lib in that commit there.
#
#     bash tool/ci/builds/app-commit.sh          needs GH_TOKEN, to read a public repository
set -uo pipefail
cd "$(git rev-parse --show-toplevel)"
named=$(git log -1 --format=%B | grep -oE 'UplinkMessenger/Uplink[@ ]+[0-9a-f]{8,40}' | grep -oE '[0-9a-f]{8,40}$' | head -1)
[ -n "$named" ] && { echo "$named"; exit 0; }
here=$(git rev-parse -q --verify HEAD:messaging/lib) || exit 0
for sha in $(gh api 'repos/UplinkMessenger/Uplink/commits?per_page=15' --jq '.[].sha' 2>/dev/null); do
  [ "$(gh api "repos/UplinkMessenger/Uplink/git/trees/$sha" --jq '.tree[] | select(.path == "lib") | .sha' 2>/dev/null)" = "$here" ] && { echo "$sha"; exit 0; }
done
exit 0
