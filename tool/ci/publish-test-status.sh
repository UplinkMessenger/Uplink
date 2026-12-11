#!/usr/bin/env bash
# Publishes a suite's results on the results branch, for Settings › E2E & Unit Tests to fetch (tool/ci/messaging-tests.yml,
# run in glyph's messaging/):
#
#     bash tool/ci/publish-test-status.sh unit logs/unit-*.jsonl
#     bash tool/ci/publish-test-status.sh e2e e2e.jsonl
#
# The branch's test_status.json is read first and the suite written into it (tool/test_status.dart --from … --out), so
# the other suite's last results stay as they were. The branch ($RESULTS) is made where there is none yet, and a push
# that finds it moved on is tried again on top of it. The checkout's own credentials push it: the run's GITHUB_TOKEN.
set -euo pipefail

suite="$1"
shift
[ "$#" -gt 0 ] || { echo "No logs to publish." >&2; exit 1; }
: "${RESULTS:?RESULTS names the results branch}"

# The app's commit, as glyph's commit message gives it ("Uplink 0.13.61 (UplinkMessenger/Uplink 99908a2a…)", "Uplink
# 0.13.60 (c29b4509)"): glyph's own commit means nothing in the app. Glyph's, marked so, where the message names none.
said=$(git log -1 --format=%B)
commit=$(printf '%s' "$said" | grep -oE '\b[0-9a-f]{8,40}\b' | tail -1 | cut -c1-8 || true)
[ -n "$commit" ] || commit="glyph:$(git rev-parse --short=8 HEAD)"
# A trial of unreleased work says so in its message, and the page says it beside the commit.
dirty=()
case "$said" in *'changes not committed'*) dirty=(--dirty) ;; esac

from=()
for log in "$@"; do from+=(--from "$log"); done

out="$RUNNER_TEMP/results"
for attempt in 1 2 3; do
  rm -rf "$out"
  git worktree prune
  if git fetch --depth 1 origin "refs/heads/$RESULTS:refs/remotes/origin/$RESULTS" 2>/dev/null; then
    git worktree add --detach "$out" "origin/$RESULTS"
  else
    # The first results this branch has had: a branch of their own, sharing nothing with the code's (and none of its
    # files checked out to start it).
    git worktree add --detach --no-checkout "$out"
    git -C "$out" checkout -q --orphan "$RESULTS"
    git -C "$out" rm -rfq --cached --ignore-unmatch .
  fi
  dart run tool/test_status.dart "$suite" "${from[@]}" --commit "$commit" ${dirty[@]+"${dirty[@]}"} --out "$out/test_status.json" | tee "$RUNNER_TEMP/said.txt"
  git -C "$out" add test_status.json
  git -C "$out" -c user.name='github-actions[bot]' -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
    commit -qm "$suite tests of Uplink $commit, run $GITHUB_RUN_ID"
  if git -C "$out" push origin "HEAD:refs/heads/$RESULTS"; then
    {
      echo "### $suite"
      echo
      echo '```'
      head -1 "$RUNNER_TEMP/said.txt"
      grep '^  failed: ' "$RUNNER_TEMP/said.txt" | head -200 || true
      echo '```'
      echo
      echo "Published to $RESULTS: https://raw.githubusercontent.com/$GITHUB_REPOSITORY/$RESULTS/test_status.json"
    } >> "$GITHUB_STEP_SUMMARY"
    exit 0
  fi
  echo "The results branch moved on: trying again on top of it ($attempt)." >&2
  sleep $((attempt * 5))
done
echo "Not published: the results branch kept moving." >&2
exit 1
