#!/usr/bin/env bash
# Puts the website's own repository at website/, for its docs builder and for the checks that hold the app and the site
# together (test/site). Uplink leaves that folder out of git. A checkout already there is left as it is. Use it as make website.
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ -f website/public/index.html ]]; then
  echo "website/ is at $(git -C website log -1 --format='%h, %cs'). To update it: git -C website pull"
  exit 0
fi
git clone --quiet ${DEPTH:+--depth "$DEPTH"} https://github.com/UplinkMessenger/website.git website
echo "website/ is at $(git -C website log -1 --format='%h, %cs')."
