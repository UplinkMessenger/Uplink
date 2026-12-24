// How a site deploy sends only what changed (tool/lib/site_delta.mjs), with the real rsync on folders of this computer.
// Unchanged files keep their times, or every browser would download them again. Run with node --test.
import { strict as assert } from 'node:assert';
import { spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, symlinkSync, utimesSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { keepTimes, siteManifest, stageSite, verifySite } from '../lib/site_delta.mjs';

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
  const run = (script) => spawnSync('sh', ['-c', 'set -e\n' + script], { input, encoding: 'utf8', env: { ...process.env, STAGE: stage, LIVE: live } });
  const tag = (base, name) => {
    const { mtimeNs, size } = statSync(join(base, name), { bigint: true });
    return mtimeNs + '-' + size;
  };
  const added = tag(app, 'added');
  const kept = run([verifySite, keepTimes, 'keep_times "$STAGE/app" "$LIVE"', 'keep_times "$STAGE/app" "$LIVE.no-deploy-before"'].join('\n'));
  assert.equal(kept.status, 0, kept.stderr);
  assert.deepEqual(kept.stdout.trim().split('\n').slice(1), ['ok 3 unchanged files keep their time', 'ok 0 unchanged files keep their time']);
  assert.equal(run(verifySite).status, 0);
  const again = same.filter(name => tag(app, name) !== tag(live, name));
  console.log('PERF|web1|files a deploy does not change and has every browser download again, of ' + same.length + '|' + again.length + '|files');
  assert.deepEqual(again, []);
  assert.equal(statSync(join(app, 'changed file')).size, statSync(join(live, 'changed file')).size);
  assert.notEqual(tag(app, 'changed file'), tag(live, 'changed file'));
  assert.equal(tag(app, 'added'), added);
});

test('a deploy keeps the times of every staged folder it puts in place, once it holds the lock', () => {
  const lines = readFileSync(new URL('../release/deploy-site.mjs', import.meta.url), 'utf8').split('\n').map(line => line.trim());
  const copies = lines.flatMap((line, at) => {
    const copy = /^\$SUDO cp -a ("\$(?:SRC|STAGE)[^"]*")(?:\/\.)? (\S+?)\/?$/.exec(line);
    return copy ? [{ at, from: copy[1], live: copy[2].replace('.next', '') }] : [];
  });
  assert.equal(copies.length, 4);
  for (const { at, from, live } of copies) {
    assert(at > lines.indexOf('flock -w 120 9'));
    assert.equal(lines[at - 1], 'keep_times ' + from + ' ' + live);
  }
});
