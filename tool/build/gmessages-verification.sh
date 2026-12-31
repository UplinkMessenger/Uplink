#!/bin/sh
# The browser step belongs to libgm. Ship exactly the version tested with
# the helper, along with its license and source reference.
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
mkdir -p "$1"
out=$(cd "$1" && pwd)
cd "$root/native/bridges/gmessages"
source=$(go list -mod=readonly -f '{{.Dir}}' go.mau.fi/mautrix-gmessages/pkg/libgm)
node - "$source/botguard.js" <<'JS'
const { readFileSync } = require('node:fs');
const { createHash } = require('node:crypto');
if (createHash('sha256').update(readFileSync(process.argv[2])).digest('hex') !== '3f09e0dd8421149fe66a522e70437cf621e7dc075b14204f56491e8fd0c837fd') {
  throw new Error('Review the Google Messages sign-in resource before updating its pin');
}
JS
cp "$source/botguard.js" "$out/messages-verification.js"
cp LICENSE "$out/messages-verification-LICENSE.txt"
cp SOURCE_URL "$out/messages-verification-SOURCE.txt"
