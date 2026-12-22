import { strict as assert } from 'node:assert';
import { spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, symlinkSync, utimesSync, writeFileSync } from 'node:fs';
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

// The server's tag for a file is its size and when it was written (Caddy's file_server; the relay's web_app.dart), so a
// file given a new time is sent again to every browser that has it.
test('what a deploy leaves alone, and what it gives a new tag', (t) => {
  const root = mkdtempSync(join(tmpdir(), 'uplink-times-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const [dir, live, stage] = ['new', 'live', 'stage'].map(n => join(root, n));
  const same = ['.same', 'assets/a font.ttf', 'assets/a font.ttf.br'];
  const then = new Date('2026-11-01T10:00:00.123Z');
  for (const base of [dir, live]) {
    mkdirSync(join(base, 'assets'), { recursive: true });
    for (const name of same) writeFileSync(join(base, name), name);
    writeFileSync(join(base, 'changed file'), base === live ? 'old' : 'new');
  }
  writeFileSync(join(dir, 'added'), 'added');
  for (const name of [...same, 'changed file']) utimesSync(join(live, name), then, then);
  const app = join(stage, 'app');
  const input = stageSite({
    ssh: () => mkdirSync(stage),
    rsync: (flags, from, to) => assert.equal(spawnSync('rsync', [...flags, from, to]).status, 0),
  }, stage, [{ name: 'app', dir, live }]);
  const run = (script) => spawnSync('sh', ['-c', script], { input, encoding: 'utf8', env: { ...process.env, STAGE: stage } });
  const tag = (base, name) => {
    const { mtimeNs, size } = statSync(join(base, name), { bigint: true });
    return mtimeNs + '-' + size;
  };
  assert.equal(run(verifySite).status, 0);
  const again = same.filter(name => tag(app, name) !== tag(live, name));
  console.log('PERF|web1|files a deploy does not change and has every browser download again, of ' + same.length + '|' + again.length + '|files');
});
