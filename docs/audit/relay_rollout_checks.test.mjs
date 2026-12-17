// Verify recovery in a mock fleet. No program is built or executed.
import assert from 'node:assert/strict';
import test from 'node:test';
import { commands, inspect, rollOut } from '../../tool/lib/relay_rollout.mjs';

async function afterFailure(failure) {
  const hosts = ['canary', 'a', 'b', 'next'].map(code => ({ code, active: false }));
  const sha = 'a'.repeat(64);
  const old = 'b'.repeat(64);
  const run = async (host, script) => {
    if (script === inspect) return 'x86_64\n' + (host.active ? sha : old);
    if (script.includes('gzip -dc')) return;
    if (script.includes('previous.next')) host.active = true;
    else if (script.includes('cat "$marker"')) host.active = false;
    else assert.fail('Unknown rollout step');
  };
  const healthy = async group => {
    if (group.length === 1 && group[0].code === 'b' && group[0].active && failure === 'member') {
      throw new Error('member failed');
    }
    if (group.length === hosts.length && hosts[2].active && failure === 'mesh') {
      throw new Error('mesh failed');
    }
  };
  const build = () => ({ sha, payload: Buffer.alloc(1) });
  await assert.rejects(rollOut(hosts, { run, build, healthy, batch: 2, canary: 'canary' }), new RegExp(failure + ' failed'));
  return hosts.filter(h => h.active).map(h => h.code);
}

test('after a failed post-canary mesh check the entire batch is restored', async () => {
  assert.deepEqual(await afterFailure('mesh'), ['canary']);
});

test('a failed batch member rolls back individually and the sibling rolls back', async () => {
  assert.deepEqual(await afterFailure('member'), ['canary']);
});

test('activation requires readiness and a rollback checks disk compatibility first', () => {
  const steps = commands({ sha: 'a'.repeat(64) }, { sha: 'b'.repeat(64) });
  assert.match(inspect, /ready compatible/);
  assert.match(steps.activate, /alive && ready required/);
  assert.match(steps.rollback, /alive && ready compatible/);
  assert.match(steps.activate, /peerJournal/);
  assert.match(steps.activate, /syncSlots/);
  assert.match(steps.rollback, /forward\.log/);
  const stop = steps.rollback.indexOf('systemctl stop');
  const check = steps.rollback.indexOf('/sync.log');
  const swap = steps.rollback.indexOf('mv "$stage" "$bin"');
  assert.ok(stop > 0 && stop < check && check < swap);
});

test('a failed recovery names the host and candidate that require review', async () => {
  const sha = 'b'.repeat(64);
  let active = false;
  await assert.rejects(rollOut([{ code: 'west' }], {
    run: async (_, step) => {
      if (step === inspect) return 'x86_64\n' + (active ? sha : 'a'.repeat(64));
      if (step.includes('previous.next')) active = true;
      if (step.includes('cat "$marker"')) throw new Error('incompatible journal');
    },
    healthy: async () => { if (active) throw new Error('not ready'); },
    build: () => ({ sha, payload: Buffer.alloc(1) }),
    batch: 1,
  }), new RegExp('west.*unverified.*' + sha + '.*incompatible journal'));
});
