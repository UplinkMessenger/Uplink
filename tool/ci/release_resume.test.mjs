// Runs tool/release/release-all.mjs whole in a scratch folder, with stand-ins for git, gh and each platform's script.
// A release that stopped half way picks up only what is missing, and never without a passed security check.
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
  mkdirSync(join(dir, 'tool/ci'));
  mkdirSync(join(dir, 'tool/release'));
  for (const file of ['release/release-all.mjs', 'lib/release_source.mjs', 'lib/release_record.mjs', 'lib/release_security.mjs']) {
    copyFileSync(new URL('../' + file, import.meta.url), join(dir, 'tool', file));
  }
  put('pubspec.yaml', 'version: 1.2.3+4');
  put('tool/lib/runners.mjs', "export const GLYPH = 'builder', UPLINK = 'publisher';");
  put('tool/lib/built_ref.mjs', "export const desktopSha = () => 'a'.repeat(40);");
  put('tool/lib/notes.mjs', 'export function requireNotes() {}');
  const source = '1'.repeat(40), relay = '2'.repeat(40);
  put('git', `#!/bin/sh
    case "$1" in
      status) ;;
      ls-tree) if [ -f flat ]; then
        printf '100644 blob ${source}\\tservices/relay/pubspec.yaml\\000100644 blob ${relay}\\tpackages/crypto/pubspec.yaml\\000'
        exit 0
      fi
      printf '160000 commit ${relay}\\trelay\\000' ;;
      show) printf '[submodule "relay"]\\n path = relay\\n url = https://example.com/uplink-relay.git\\n' ;;
      *) echo ${source} ;;
    esac
  `);
  put('gh', '#!/bin/sh\necho ' + source + '\n');
  put('tool/ci/security.mjs', `
    import { readFileSync, writeFileSync } from 'node:fs';
    const arg = key => process.argv[process.argv.indexOf(key)+1];
    const mode = readFileSync('security-mode','utf8');
    if (mode === 'missing') process.exit(0);
    const lines = [
      {repo:'Uplink',commit:arg('--revision'),state:'passed'},
      {repo:'uplink-relay',commit:'${relay}',state:'passed'},
    ];
    if (mode === 'mismatch') lines[1].commit = '${source}';
    if (mode === 'source') lines[0].commit = '${relay}';
    if (mode === 'partial' || mode === 'flat') lines.pop();
    if (mode === 'duplicate') lines.push(lines[1]);
    if (mode === 'failed' || mode === 'unknown') lines[1].state = mode;
    console.error('private finding text');
    writeFileSync(arg('--counts'), JSON.stringify({run:mode === 'stale' ? 'old' : arg('--release-run'), lines}));
  `);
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
      if (['apk', 'mac', 'web'].includes(platform)) {
        // Guard completion does not unlock the native build directory.
        writeFileSync('flutter-hook', platform, {flag: 'wx'});
        console.log('ok the guard tests pass');
        await new Promise(r => setTimeout(r, 160));
        unlinkSync('flutter-hook');
        console.log('ok Flutter build complete');
      }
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
    put('tool/release/' + tool + '.mjs', script);
  }
  const start = (...args) => spawnSync(process.execPath, ['--import', './mock.mjs', 'tool/release/release-all.mjs', ...args], {
    cwd: dir, encoding: 'utf8', env: { ...process.env, PATH: dir + ':' + process.env.PATH },
  });
  const calls = () => readFileSync(join(dir, 'calls'), 'utf8').trim().split('\n').filter(Boolean);
  put('calls','');
  const blocked = (...args) => {
    const before = calls();
    for (const state of ['missing','stale','failed','unknown','source','mismatch','partial','duplicate']) {
      put('security-mode',state);
      const result = start(...args);
      assert.notEqual(result.status, 0, state);
      assert.match(result.stderr, /Security check/, state);
      assert.doesNotMatch(result.stdout + result.stderr, /private finding text/);
      assert.deepEqual(calls(), before, state);
    }
    put('security-mode','passed');
  };
  put('gh', '#!/bin/sh\necho ' + relay + '\n');
  const wrong = start('--relay-first');
  assert.match(wrong.stderr, /Release source differs/);
  assert.deepEqual(calls(), []);
  put('gh', '#!/bin/sh\necho ' + source + '\n');
  const signing = ['--windows-signer-sha', 'a'.repeat(40)];
  assert.match(start(...signing).stderr, /signer commit and run number/);
  assert.match(start('--windows-run', '15', '--windows-signer-sha', 'bad').stderr, /signer commit and run number/);
  put('gh', '#!/bin/sh\necho ' + relay + '\n');
  assert.match(start(...signing, '--windows-run', '15').stderr, /signing tree differs/);
  put('gh', '#!/bin/sh\necho ' + source + '\n');
  assert.deepEqual(calls(), []);
  blocked('--relay-first');
  const first = start('--relay-first');
  assert.match(first.stderr, /Release incomplete/);
  assert.doesNotMatch(first.stderr, /EEXIST.*flutter-hook/);
  assert.deepEqual(calls().slice(0, 2), ['deploy-relays --deploy', 'deploy-relays --deploy --primary']);
  assert(calls().filter(line => line.startsWith('release-github')).every(line => line.includes('--draft')));
  blocked();
  const next = start(...signing);
  assert.equal(next.status, 0, next.stderr);
  const count = name => calls().filter(line => line.startsWith(name + ' ')).length;
  assert.equal(count('publish-source'), 0);
  assert.ok(calls().some(l => l.startsWith('release-windows ') && l.includes('--on uplink --sha ' + source)));
  assert.equal(count('release-mac'), 1);
  assert.equal(count('release-site-versions'), 1);
  assert.equal(count('release-windows'), 2);
  assert(calls().some(l => l.startsWith('release-windows ') && l.includes('--run 15')));
  assert.equal(calls().filter(l => l.startsWith('release-github ') && !l.includes('--draft')).length, 1);
  const record = JSON.parse(readFileSync(join(dir, 'build/releases/1.2.3.json')));
  assert.equal(record.stages.github.step, 'published');
  assert.equal(record.windowsSigner, 'a'.repeat(40));
  assert(calls().some(l => l.startsWith('release-windows ') && l.includes('--on glyph --sha ' + record.windowsSigner) && l.includes('--run 15')));
  assert.match(start('--windows-signer-sha', 'b'.repeat(40)).stderr, /signer changed/);
  assert.equal(record.securityRuns.length, 2);
  assert.notEqual(record.securityRuns[0].run,record.securityRuns[1].run);
  assert.deepEqual(record.securityRuns[1].revisions, {Uplink:source,'uplink-relay':relay});
  assert(record.timeline.some(e => e.name === 'windows' && e.step === 'waiting for CI'));
  assert.equal(Object.keys(record.feeds).length, 5);

  put('flat','');
  // The flattened checkout must reject reports containing unbound component commits.
  const extra = start();
  assert.match(extra.stderr, /Security check/);
  put('security-mode','flat');
  const flat = start();
  assert.equal(flat.status,0,flat.stderr);
  const flatRecord = JSON.parse(readFileSync(join(dir, 'build/releases/1.2.3.json')));
  assert.deepEqual(flatRecord.securityRuns.at(-1).revisions, {Uplink:source});
});
