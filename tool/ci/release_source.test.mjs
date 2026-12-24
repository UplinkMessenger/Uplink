// A release is made only from a clean checkout of the commit on GitHub's main (tool/lib/release_source.mjs). git and gh
// are stand-ins here, and any command but the expected read-only ones fails the test.
import assert from 'node:assert/strict';
import test from 'node:test';
import {verifyReleaseSource} from '../lib/release_source.mjs';

const sha = '1'.repeat(40);
function check(status, main) {
  const commands = new Map([
    ['git rev-parse HEAD', sha],
    ['git status --porcelain --ignore-submodules=none', status],
    ['gh api repos/UplinkMessenger/Uplink/commits/main --jq .sha', main],
  ]);
  return verifyReleaseSource('.', (cmd, args) => {
    const action = [cmd, ...args].join(' ');
    assert.ok(commands.has(action), action);
    return commands.get(action);
  });
}

test('release checks use only read commands and require the exact clean public commit', () => {
  assert.equal(check('', sha), sha);
  assert.throws(() => check(' M lib/main.dart', sha), /clean checkout/);
  assert.throws(() => check('', '2'.repeat(40)), /differs/);
  assert.throws(() => check('', ''), /differs/);
});
