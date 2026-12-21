#!/usr/bin/env bash
# Work only on the generated branch. Never check out companion repository code.
set -euo pipefail
script="$(cd "$(dirname "$0")" && pwd)/project_status.mjs"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
cd "$dir"
git init -q --initial-branch=project-status
git remote add origin https://github.com/UplinkMessenger/Uplink.git
if [[ -n $(git ls-remote --heads origin refs/heads/project-status) ]]; then
  git fetch --quiet --depth=1 origin refs/heads/project-status
  git update-ref refs/heads/project-status FETCH_HEAD
  # Read the previous data as blobs, without unpacking any other files.
  while IFS= read -r name; do
    [[ $name =~ ^[a-z0-9-]+\.json$ ]] || continue
    git show "FETCH_HEAD:$name" > "$name"
  done < <(git ls-tree --name-only FETCH_HEAD)
fi

result=0
node "$script" "$dir" || result=$?
# Exit 2 means a transient failure with a last-known report on disk.
# Publish the healthy projects, then mark the run for attention.
if [[ $result != 0 && $result != 2 ]]; then exit "$result"; fi
git add -- *.json *.svg
if ! git diff --cached --quiet; then
  if [[ ${GITHUB_ACTIONS:-} == true ]]; then
    git config user.name "github-actions[bot]"
    git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
  fi
  git commit -q -m 'Refresh project README graphics from completed CI runs'
  git -c credential.helper= -c 'credential.helper=!gh auth git-credential' push origin HEAD:refs/heads/project-status
fi
exit "$result"
