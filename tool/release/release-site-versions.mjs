#!/usr/bin/env node
// Puts a release's version numbers and download sizes on the live home and download pages, once every platform is out.
// tool/release/release-all.mjs runs it near the end. With --dry-run it only says what would change.
// Refresh the two pages already served, including their no-JavaScript download
// sizes. Never replace the rest of the site with a release checkout's snapshot.
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { parseArgs } from 'node:util';
import { loadEnv, openBox } from '../lib/box.mjs';
import { readFeeds, withVersions } from '../lib/site_ship.mjs';

const { values } = parseArgs({ options: { 'dry-run': { type: 'boolean' }, 'keep-connection': { type: 'boolean' } } });
const version = readFileSync(new URL('../../pubspec.yaml', import.meta.url), 'utf8').match(/^version:\s*(\d+\.\d+\.\d+)\+/m)[1];
const feeds = await readFeeds();
for (const name of ['apk', 'linux', 'windows', 'mac']) {
  const d = feeds[name];
  if (d?.version !== version || !(d.dmg ?? d).bytes) throw new Error(name + ' is not ready for ' + version);
}
const digest = data => createHash('sha256').update(data).digest('hex');
const box = openBox(loadEnv());
box.logIn();
try {
  for (const page of ['index.html', 'download/index.html']) {
    const path = '/opt/ghost-sms-site/' + page;
    const result = box.exec('cat ' + path, { stdio: ['ignore', 'pipe', 'inherit'] });
    if (result.status !== 0) throw new Error('Cannot read ' + page);
    const before = result.stdout.toString('utf8');
    if (digest(before) !== digest(result.stdout)) throw new Error(page + ' is not UTF-8');
    const after = withVersions(before, feeds);
    if (after === before) {
      console.log(page, 'already current');
      continue;
    }
    console.log(page, 'updating labels for', version);
    if (values['dry-run']) continue;
    // The same lock as deploy-site. Check for another edit since the read and
    // verify the staged file before renaming it on the same filesystem.
    const updated = box.exec(`set -eu
SUDO=; [ "$(id -u)" -eq 0 ] || SUDO=sudo
exec 9>"$HOME/.uplink-site.lock"
flock -w 120 9
test "$(sha256sum ${path} | cut -d' ' -f1)" = ${digest(before)}
tmp=$($SUDO mktemp ${path}.XXXXXXXX)
trap '$SUDO rm -f "$tmp"' EXIT
$SUDO tee "$tmp" >/dev/null
test "$($SUDO sha256sum "$tmp" | cut -d' ' -f1)" = ${digest(after)}
$SUDO chmod --reference=${path} "$tmp"
$SUDO chown --reference=${path} "$tmp"
$SUDO mv -f "$tmp" ${path}
trap - EXIT`, { input: after });
    if (updated.status !== 0) throw new Error('Failed to refresh ' + page);
  }
} finally {
  if (!values['keep-connection']) box.close();
}
