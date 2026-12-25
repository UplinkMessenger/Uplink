// The parts a release is made of, tried without a server: resuming only from unchanged sources, judging what each
// update feed says, packing the web build, and rolling relays out with a canary first. Run with node --test.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { copyFileSync, mkdtempSync, readdirSync, rmSync, writeFileSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { gunzipSync, brotliDecompressSync } from 'node:zlib';
import { verifyInputs } from '../lib/built_ref.mjs';
import { verifyFeed } from '../lib/release_record.mjs';
import { rollOut, commands } from '../lib/relay_rollout.mjs';
import { packWeb } from '../lib/web_pack.mjs';

const sha = 'a'.repeat(64), old = 'b'.repeat(64);
test('resume rejects changed or incomplete inputs in either direction', () => {
  const files = new Map([['pubspec.yaml', '100644:1'], ['native/p2p/Cargo.lock', '100644:2']]);
  const tree = [...files.keys()].map((path, i) => ({ type: 'blob', path, mode: '100644', sha: String(i + 1) }));
  verifyInputs(files, { tree });
  assert.throws(() => verifyInputs(files, { tree, truncated: true }));
  assert.throws(() => verifyInputs(files, { tree: tree.slice(0, 1) }));
  assert.throws(() => verifyInputs(files, { tree: [...tree, { type: 'blob', path: 'lib/new.dart' }] }));
  assert.throws(() => verifyInputs(files, { tree: [{ ...tree[0], sha: '3' }, tree[1]] }));
});

test('a part built from its own repository is compared by its commit, or by its files where a runner had a copy', () => {
  const files = new Map([['pubspec.yaml', '100644:1'], ['native/p2p/Cargo.lock', '100644:2']]);
  const pins = new Map([['native/p2p', 'c']]);
  const app = { type: 'blob', path: 'pubspec.yaml', mode: '100644', sha: '1' };
  verifyInputs(files, { tree: [app, { type: 'commit', path: 'native/p2p', sha: 'c' }] }, pins);
  verifyInputs(files, { tree: [app, { type: 'blob', path: 'native/p2p/Cargo.lock', mode: '100644', sha: '2' }] }, pins);
  assert.throws(() => verifyInputs(files, { tree: [app, { type: 'commit', path: 'native/p2p', sha: 'd' }] }, pins), /native\/p2p/);
  assert.throws(() => verifyInputs(files, { tree: [app, { type: 'commit', path: 'native/other', sha: 'd' }] }, pins), /native\/other/);
});

test('feed checks distinguish pending, live, newer, changed and wrong-run builds', () => {
  const record = { version: '1.0.1', build: 7, runs: { linux: '123' }, feeds: {} };
  const tar = { sha256: sha, url: 'linux.tar.gz', bytes: 50 };
  const feed = { ...tar, tar, version: record.version, versionCode: 7, run: 123, url: 'linux.deb' };
  assert.equal(verifyFeed(record, 'linux', feed), true);
  assert.equal(verifyFeed(record, 'linux', { version: '1.0.0' }), false);
  for (const other of [{ version: '1.0.2' }, { versionCode: 8 }, { run: 124 }, { tar: null }]) {
    assert.throws(() => verifyFeed(record, 'linux', { ...feed, ...other }));
  }
  record.feeds['linux.json'] = feed;
  assert.throws(() => verifyFeed(record, 'linux', { ...feed, tar: { ...tar, sha256: old } }));
  assert.throws(() => verifyFeed(record, 'linux', { version: '1.0.0' }));
  assert.equal(verifyFeed(record, 'mac', { ...feed, dmg: tar, versionCode: 503827 }), true);
});

test('warm web encodings decode to the current input, and corrupt entries are rebuilt', async t => {
  const root = mkdtempSync(join(tmpdir(), 'web-pack-'));
  t.after(() => rmSync(root, { force: true, recursive: true }));
  const file = join(root, 'app.js'), cache = join(root, 'cache');
  const input = Buffer.from('app'.repeat(2000));
  writeFileSync(file, input);
  const pack = () => packWeb(root, [file], cache);
  assert.equal((await pack()).built, 1);
  assert.equal((await pack()).hits, 1);
  for (const key of readdirSync(cache)) writeFileSync(join(cache, key), 'bad');
  assert.equal((await pack()).built, 1);
  assert.deepEqual(gunzipSync(readFileSync(file + '.gz')), input);
  assert.deepEqual(brotliDecompressSync(readFileSync(file + '.br')), input);
  writeFileSync(file, Buffer.from('new'.repeat(2000)));
  assert.equal((await pack()).built, 1);
});

test('the words of another language, as a browser is sent them', async t => {
  const root = mkdtempSync(join(tmpdir(), 'web-words-'));
  t.after(() => rmSync(root, { force: true, recursive: true }));
  const words = ['app_en.arb', 'app_de.arb', 'emoji.tsv'];
  const files = ['l10n/app_en.arb', 'l10n/app_de.arb', 'emoji/emoji.tsv', 'art/orbit/peaks.webp'].map(name => {
    const file = join(root, name.split('/').at(-1));
    copyFileSync(new URL('../../assets/' + name, import.meta.url), file);
    return file;
  });
  const { sizes } = await packWeb(root, files, join(root, 'cache'));
  const sent = names => names.reduce((n, name) => n + sizes.get(name).sent, 0);
  console.log('PERF|web3|the words of the app in German, sent before the first frame|' + sent(['app_en.arb', 'app_de.arb']) + '|bytes');
  console.log('PERF|web3|the emoji list|' + sent(['emoji.tsv']) + '|bytes');
  for (const name of words) {
    const raw = readFileSync(join(root, name));
    assert.deepEqual(brotliDecompressSync(readFileSync(join(root, name + '.br'))), raw);
    assert.deepEqual(gunzipSync(readFileSync(join(root, name + '.gz'))), raw);
  }
  // A third of its size or less; the exact bytes are brotli's own to change.
  const raw = words.slice(0, 2).reduce((n, name) => n + sizes.get(name).raw, 0);
  assert(sent(words.slice(0, 2)) < raw * 0.35, sent(words.slice(0, 2)) + ' of ' + raw);
  // A picture is packed as it is.
  assert.deepEqual(readdirSync(root).filter(name => name.startsWith('peaks')), ['peaks.webp']);
});

test('every remote relay command parses as POSIX shell', () => {
  for (const script of Object.values(commands({ sha: old }, { sha }))) {
    const check = spawnSync('sh', ['-n'], { input: script });
    assert.equal(check.status, 0, String(check.stderr));
  }
});

function rollout(failure) {
  const hosts = ['a', 'b', 'c', 'd'].map(code => ({ code }));
  const events = [];
  const run = async (host, script) => {
    const { code } = host;
    if (script.includes('uname -m')) return (code === 'c' ? 'aarch64' : 'x86_64') + '\n' + (host.active || code === 'd' ? sha : old);
    const action = script.includes('gzip -dc') ? 'stage' : script.includes('previous.next') ? 'activate' : 'rollback';
    events.push(action + code);
    if (failure === 'stage' && code === 'c') throw new Error('bad file');
    if (action === 'activate') host.active = true;
    if (action === 'rollback') host.active = false;
  };
  const healthy = async group => {
    if (failure === 'health' && group.some(h => h.active)) throw new Error('missing mesh');
  };
  const build = arch => {
    events.push(arch);
    return { sha, payload: Buffer.alloc(1) };
  };
  return { events, deploy: () => rollOut(hosts, { run, build, healthy, batch: 2, canary: 'b' }) };
}

test('one build per architecture, verify all before canary, skip healthy unchanged host', async () => {
  const { events, deploy } = rollout();
  await deploy();
  assert.deepEqual(events, ['x64', 'arm64', 'stagea', 'stageb', 'stagec', 'activateb', 'activatea', 'activatec']);
});
test('a bad stage prevents every restart, and a bad canary is rolled back before a batch', async () => {
  const stage = rollout('stage');
  await assert.rejects(stage.deploy(), /bad file/);
  assert(!stage.events.some(e => e.startsWith('activate')));
  const canary = rollout('health');
  await assert.rejects(canary.deploy(), /rolled back/);
  assert.deepEqual(canary.events.slice(-2), ['activateb', 'rollbackb']);
});
