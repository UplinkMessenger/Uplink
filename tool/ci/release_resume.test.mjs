import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';

test('a partial release resumes only the missing platform and publishes one verified draft', t => {
  const dir = mkdtempSync(join(tmpdir(), 'uplink-release-test-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  mkdirSync(join(dir, 'tool/lib'), { recursive: true });
  const put = (path, data) => writeFileSync(join(dir, path), data, { mode: 0o755 });
  for (const file of ['release-all.mjs', 'lib/release_record.mjs']) {
    copyFileSync(new URL('../' + file, import.meta.url), join(dir, 'tool', file));
  }
  put('pubspec.yaml', 'version: 1.2.3+4');
  put('tool/lib/runners.mjs', "export const GLYPH = 'builder', UPLINK = 'publisher';");
  put('tool/lib/built_ref.mjs', "export const desktopSha = () => 'a'.repeat(40);");
  put('tool/lib/notes.mjs', 'export function requireNotes() {}');
  put('git', '#!/bin/sh\nif [ "$1" != status ]; then echo 123; fi\n');
  put('gh', '#!/bin/sh\necho 123\n');
  put('mock.mjs', `
    import { existsSync, readFileSync } from 'node:fs';
    globalThis.fetch = async url => {
      const name = new URL(url).pathname.slice(1).replace('app/version.json', 'web.json');
      return { ok: true, json: async () => existsSync(name) ? JSON.parse(readFileSync(name)) : { version: '1.2.2' } };
    };
  `);
  const script = `
    import { appendFileSync, existsSync, readFileSync, writeFileSync, unlinkSync } from 'node:fs';
    import { basename } from 'node:path';
    const tool = basename(process.argv[1], '.mjs');
    const args = process.argv.slice(2);
    appendFileSync('calls', tool + ' ' + args.join(' ') + '\\n');
    if (tool === 'release-github') {
      writeFileSync('draft-lock', 'locked', { flag: 'wx' });
      await new Promise(r => setTimeout(r, 25));
      unlinkSync('draft-lock');
    } else if (tool.startsWith('release') && tool !== 'release-site-versions') {
      const platform = tool === 'release' ? 'apk' : tool.slice(8);
      const run = platform === 'windows' ? 15 : platform === 'linux' ? 16 : undefined;
      if (run) console.log('  run ' + run + ' at ' + 'a'.repeat(40));
      if (platform === 'windows' && !args.includes('--run')) process.exitCode = 1;
      else {
        const file = { bytes: 42, sha256: 'd'.repeat(64), url: 'download' };
        writeFileSync(platform + '.json', JSON.stringify({ ...file, version: '1.2.3', versionCode: 4, build_number: '4', tar: file, dmg: file, run }));
      }
    }
  `;
  for (const tool of ['publish-source', 'release', 'release-mac', 'release-linux', 'release-windows', 'release-web', 'release-github', 'deploy-relays', 'release-site-versions']) {
    put('tool/' + tool + '.mjs', script);
  }
  const start = (...args) => spawnSync(process.execPath, ['--import', './mock.mjs', 'tool/release-all.mjs', ...args], {
    cwd: dir, encoding: 'utf8', env: { ...process.env, PATH: dir + ':' + process.env.PATH },
  });
  const calls = () => readFileSync(join(dir, 'calls'), 'utf8').trim().split('\n');
  const first = start('--relay-first');
  assert.match(first.stderr, /Release incomplete/);
  assert.deepEqual(calls().slice(0, 2), ['deploy-relays --deploy', 'deploy-relays --deploy --primary']);
  assert(calls().filter(line => line.startsWith('release-github')).every(line => line.includes('--draft')));
  const next = start();
  assert.equal(next.status, 0, next.stderr);
  const count = name => calls().filter(line => line.startsWith(name + ' ')).length;
  assert.equal(count('publish-source'), 1);
  assert.equal(count('release-mac'), 1);
  assert.equal(count('release-site-versions'), 1);
  assert.equal(count('release-windows'), 2);
  assert(calls().some(l => l.startsWith('release-windows ') && l.includes('--run 15')));
  assert.equal(calls().filter(l => l.startsWith('release-github ') && !l.includes('--draft')).length, 1);
  const record = JSON.parse(readFileSync(join(dir, 'build/releases/1.2.3.json')));
  assert.equal(record.stages.github.step, 'published');
  assert(record.timeline.some(e => e.name === 'windows' && e.step === 'waiting for CI'));
  assert.equal(Object.keys(record.feeds).length, 5);
});
