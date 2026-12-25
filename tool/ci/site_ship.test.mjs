// How the website ships (tool/lib/site_ship.mjs): its pages lose their comments and gain the versions out now, and an old
// checkout is counted as behind. Run with node --test.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, test } from 'node:test';
import { commitsBehind, shipCopy } from '../lib/site_ship.mjs';

const temp = mkdtempSync(join(tmpdir(), 'site-ship-'));
after(() => rmSync(temp, { recursive: true, force: true }));

test('a shipped copy has no comments and says the versions out now, and the original is left alone', async () => {
  const site = join(temp, 'site'), out = join(temp, 'out');
  mkdirSync(site);
  const page = '<!-- a note --><b id="now">1.0.0</b><script>// <!-- kept --></script>';
  writeFileSync(join(site, 'index.html'), page);
  await shipCopy(site, { apk: { version: '2.3.4', bytes: 1 } }, out);
  assert.equal(readFileSync(join(out, 'index.html'), 'utf8'), '<b id="now">2.3.4</b><script>// <!-- kept --></script>');
  assert.equal(readFileSync(join(site, 'index.html'), 'utf8'), page);
});

test('a checkout behind the main of its origin is counted as behind, one with work on top is not', () => {
  const git = (dir, ...args) => execFileSync('git', ['-C', dir, '-c', 'user.name=t', '-c', 'user.email=t@example.com', ...args], { stdio: 'pipe' });
  const origin = join(temp, 'origin'), old = join(temp, 'old'), work = join(temp, 'work');
  mkdirSync(origin);
  git(origin, 'init', '-q', '-b', 'main');
  git(origin, 'commit', '-q', '--allow-empty', '-m', 'one');
  git(temp, 'clone', '-q', origin, old);
  git(origin, 'commit', '-q', '--allow-empty', '-m', 'two');
  git(origin, 'commit', '-q', '--allow-empty', '-m', 'three');
  git(temp, 'clone', '-q', origin, work);
  git(work, 'commit', '-q', '--allow-empty', '-m', 'mine');
  assert.equal(commitsBehind(old), 2);
  assert.equal(commitsBehind(work), 0);
});
