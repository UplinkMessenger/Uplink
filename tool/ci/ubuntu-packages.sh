#!/usr/bin/env bash
# Only use Ubuntu's signed package indexes. Extra feeds on hosted runners
# can reject requests even when Ubuntu's archive is fully available.
set -euo pipefail
sources=/etc/apt/sources.list.d/ubuntu.sources
if [[ ! -s "$sources" ]]; then
  sources=/etc/apt/sources.list
fi
test -s "$sources"
options=(-o "Dir::Etc::SourceList=$sources" -o Dir::Etc::SourceParts=-)
sudo apt-get "${options[@]}" update -qq
sudo apt-get "${options[@]}" install -y --no-install-recommends "$@"
