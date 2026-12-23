import { strict as assert } from 'node:assert';
import { execFile } from 'node:child_process';
import { mkdtempSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { promisify } from 'node:util';

// Requires make bootstrap. Use two real relay processes and stand in only for the GUI.
test('concurrent launches use private profiles, live loopback relays and independent shutdown', async t => {
  const bin = mkdtempSync(join(tmpdir(), 'uplink-launch-test-'));
  t.after(() => rmSync(bin, { recursive: true, force: true }));
  writeFileSync(join(bin, 'flutter'), `#!/usr/bin/env node
const assert = require('node:assert/strict');
const env = process.env;
assert.equal(env.GHOST_DESK_BONJOUR, 'off');
assert.equal(env.GHOST_DESK_UPDATES, 'off');
assert.equal(env.GHOST_DESK_PEERS, '');
assert.ok(process.argv.includes('--dart-define=UPLINK_LOW_MEMORY=true'));
assert.equal(env.MALLOC_ARENA_MAX, '2');
const hub = process.argv.find(arg => arg.startsWith('--dart-define=GHOST_HUB=')).split('=').pop();
const socket = require('node:net').connect(Number(new URL(hub).port), '127.0.0.1', () => {
  socket.end();
  console.log(JSON.stringify({profile: env.GHOST_DESK_DIR, hub}));
});
`, { mode: 0o700 });
  const start = async () => {
    const { stdout } = await promisify(execFile)(process.execPath, ['tool/dev/desktop.mjs'], {
      env: { ...process.env, PATH: bin + ':' + process.env.PATH, TMPDIR: bin, LOW_MEMORY: '1' },
      timeout: 90000,
    });
    const { profile, hub } = JSON.parse(stdout.trim().split('\n').at(-1));
    assert.ok(profile.startsWith(bin + '/uplink-'));
    assert.equal(statSync(profile).mode & 0o777, 0o700);
    assert.match(hub, /^ws:\/\/127\.0\.0\.1:[1-9]\d*\/hub$/);
    const pid = Number(/relay PID (\d+)/.exec(stdout)[1]);
    assert.throws(() => process.kill(pid, 0), { code: 'ESRCH' });
    return { profile, hub };
  };
  const [a, b] = await Promise.all([start(), start()]);
  assert.notEqual(a.profile, b.profile);
  assert.notEqual(a.hub, b.hub);
});
