#!/bin/zsh
set -eu
cd "${0:a:h}/../.."
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
exec python3 -B tool/design-studio/run.py
