#!/usr/bin/env bash
# Publish just the three generated files, never the application's working tree.
set -euo pipefail
repo=https://github.com/UplinkMessenger/Uplink.git
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
cp "$1"/{latest.json,uplink.svg,uplink-mobile.svg} "$dir/"
cd "$dir"
git init --quiet --initial-branch=readme-status
git remote add origin "$repo"
if [[ -n $(git ls-remote --heads origin refs/heads/readme-status) ]]; then
  git fetch --quiet --depth=1 origin refs/heads/readme-status
  git show FETCH_HEAD:latest.json > previous.json
  if node -e 'process.exit(require("./previous.json").ended > require("./latest.json").ended ? 0 : 1)'; then
    echo 'A newer run is already published.'
    exit 0
  fi
  git update-ref refs/heads/readme-status FETCH_HEAD
fi
git add -- latest.json uplink.svg uplink-mobile.svg
if git diff --cached --quiet; then exit 0; fi
if [[ ${GITHUB_ACTIONS:-} == true ]]; then
  git config user.name "github-actions[bot]"
  git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
fi
git commit --quiet -m "Refresh Uplink live test results from run ${GITHUB_RUN_ID:?}"
git -c credential.helper= -c 'credential.helper=!gh auth git-credential' push origin HEAD:refs/heads/readme-status
