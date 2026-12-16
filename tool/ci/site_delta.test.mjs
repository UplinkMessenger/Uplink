import { strict as assert } from 'node:assert';
import { spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { siteManifest, stageSite, verifySite } from '../lib/site_delta.mjs';

test('rsync reuses equal files, replaces same-size changes and drops deletions', (t) => {
  const root = mkdtempSync(join(tmpdir(), 'uplink-delta-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const [dir, live, stage] = ['new', 'live', 'stage'].map(n => join(root, n));
  for (const base of [dir, live]) {
    mkdirSync(base);
    writeFileSync(join(base, '.same'), 'same');
    writeFileSync(join(base, 'changed file'), base === live ? 'old' : 'new');
  }
  writeFileSync(join(live, 'removed'), 'gone');
  const trees = [{ name: 'app', dir, live }];
  const input = stageSite({
    ssh: () => mkdirSync(stage),
    rsync: (flags, from, to) => {
      const r = spawnSync('rsync', [...flags, from, to], { encoding: 'utf8' });
      assert.equal(r.status, 0, r.stderr);
      assert.match(r.stdout, /Total transferred file size: 3 /);
    },
  }, stage, trees);
  const check = () => spawnSync('sh', ['-c', verifySite], { input, env: { ...process.env, STAGE: stage } }).status;
  assert.equal(check(), 0);
  const app = join(stage, 'app');
  writeFileSync(join(app, '.same'), 'oops');
  assert.notEqual(check(), 0);
  assert.equal(readFileSync(join(live, '.same'), 'utf8'), 'same');
  writeFileSync(join(app, '.same'), 'same');
  writeFileSync(join(app, 'unexpected'), 'extra');
  assert.notEqual(check(), 0);
  rmSync(join(app, 'unexpected'));
  rmSync(join(app, '.same'));
  assert.notEqual(check(), 0);
  symlinkSync(live, join(dir, 'link'));
  assert.throws(() => siteManifest(trees), /regular file/);
});
