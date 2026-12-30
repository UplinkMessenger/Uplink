// The check that stops a deploy from turning off a relay's sign-in protections (tool/lib/relay_policy.py), on made-up
// settings. Also reads the script tool/release/deploy-relay.mjs would send, for its order and for leaked secrets.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, copyFileSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

const guard = fileURLToPath(new URL('../lib/relay_policy.py', import.meta.url));
const hub = 'GHOST_HUB_NAMES=one.example,other.example\n';
const account = hub + 'GHOST_ACCT_APPROVAL=1\n';
const base = 'GHOST_TURN_SECRET=must-stay-private\n';
function fixture(t) {
  const dir = mkdtempSync(join(tmpdir(), 'relay-policy-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return dir;
}
function simulate(t, desired, { role='account', old='', live=old, mode='check', exception='-', ready='yes' } = {}) {
  const dir = fixture(t);
  writeFileSync(join(dir, 'new'), base + desired);
  writeFileSync(join(dir, 'old'), base + old);
  writeFileSync(join(dir, 'process'), (base + live).replaceAll('\n', '\0'));
  const r = spawnSync('python3', ['-I', guard, mode, role, ready, exception, 'new', 'old', 'process'], { cwd: dir, encoding: 'utf8' });
  assert.doesNotMatch(r.stderr + r.stdout, /must-stay-private/);
  return r.status;
}

test('account and regional roles bind public names, private roles may start without them', t => {
  assert.equal(simulate(t, account), 0);
  assert.equal(simulate(t, hub), 1);
  assert.equal(simulate(t, account, {ready:'no'}), 1);
  assert.equal(simulate(t, account, {ready:'no', old:account}), 0);
  assert.equal(simulate(t, hub, {role:'regional'}), 0);
  assert.equal(simulate(t, '', {role:'regional'}), 1);
  assert.equal(simulate(t, '', {role:'private'}), 0);
  assert.equal(simulate(t, account + 'GHOST_PUBLIC_HUB=wss://missing.example/hub\n'), 1);
});

test('role changes preserve both installed and live controls unless the exact waiver is current', t => {
  assert.equal(simulate(t, hub, {live:account,role:'regional'}), 1);
  assert.equal(simulate(t, hub, {old:account,live:'',role:'private'}), 1);
  assert.equal(simulate(t, account.replace(',other.example',''), {old:account}), 1);
  assert.equal(simulate(t, hub, {old:account,exception:'approval:OPS-1@2000-01-01'}), 1);
  assert.equal(simulate(t, hub, {old:account,exception:'hub:OPS-1@2099-01-01'}), 1);
  assert.equal(simulate(t, hub, {old:account,exception:'approval:OPS-1@2099-01-01'}), 0);
  assert.equal(simulate(t, account, {mode:'verify',live:hub}), 1);
  assert.equal(simulate(t, account, {mode:'verify',live:account}), 0);
});

test('deployment checks run before install and after restart without printing secrets', t => {
  const dir = fixture(t);
  mkdirSync(join(dir,'tool/lib'), { recursive:true });
  mkdirSync(join(dir, 'services/relay'), {recursive: true});
  mkdirSync(join(dir, 'tool/release'));
  copyFileSync(guard, join(dir,'tool/lib/relay_policy.py'));
  copyFileSync(new URL('../release/deploy-relay.mjs', import.meta.url), join(dir,'tool/release/deploy-relay.mjs'));
  writeFileSync(join(dir,'dart'), '#!/bin/sh\n[ "$1" = --version ] || touch "$9"\n', {mode:0o700});
  const qa = 'a'.repeat(32) + ',2099-01-01T00:00:00Z';
  const run = value => {
    writeFileSync(join(dir,'config'), account + 'GHOST_FEEDBACK_QA=' + value + '\n');
    return spawnSync(process.execPath, ['tool/release/deploy-relay.mjs','--print','--env','config','--clients-ready'], {
      cwd:dir, encoding:'utf8', env:{...process.env,DART:join(dir,'dart')},
    });
  };
  assert.equal(run('invalid').status,1);
  const r = run(qa);
  assert.equal(r.status,0,r.stderr);
  assert.ok(!(r.stdout+r.stderr).includes(qa));
  const script = r.stdout.slice(r.stdout.indexOf('set -e\n'));
  assert.match(script,/check_policy check[\s\S]+install -m 600[\s\S]+restart ghost-relay[\s\S]+check_policy verify/);
  // A cold start originally failed the one-shot banner check before
  // reaching the bounded readiness loop. Exercise the actual emitted shell.
  const probe = script.slice(script.indexOf('attempt=0', script.indexOf('restart ghost-relay')), script.indexOf('echo "ok the relay is running'));
  assert.match(probe, /until relay_ready;[\s\S]+ANSWER=\$\(curl/);
  const runProbe = (readyAfter, banner) => spawnSync('sh', ['-e'], {
    input: `sleep() { :; }
      relay_ready() { [ "$attempt" -ge ${readyAfter} ]; }
      curl() { echo "${banner}"; }
      journalctl() { :; }
      ${probe}`,
    encoding: 'utf8',
  }).status;
  assert.equal(runProbe(5, 'Ghost Messaging relay'), 0);
  assert.equal(runProbe(50, 'Ghost Messaging relay'), 1);
  assert.equal(runProbe(5, 'unexpected'), 1);
  assert.equal(spawnSync('sh',['-n'], {input:script}).status,0);
});
