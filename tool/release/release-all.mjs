#!/usr/bin/env node
// Releases pubspec.yaml's version for Android, Mac, Windows, Linux and the web, then updates the website's labels and
// publishes the GitHub release. How far it got is kept in build/releases/<version>.json.
// Run in a clean, dedicated release checkout. Repeat the command to resume.
// --status only reads. --relay-first is for changes needing compatible servers first.
import { execFileSync, spawn } from 'node:child_process';
import { existsSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { createInterface } from 'node:readline';
import { fileURLToPath } from 'node:url';
import { parseArgs } from 'node:util';
import { checkReleaseSecurity } from '../lib/release_security.mjs';
import { verifyReleaseSource } from '../lib/release_source.mjs';
import { requireNotes } from '../lib/notes.mjs';
import { claimRelease, feeds, readFeed, verifyFeed } from '../lib/release_record.mjs';
import { UPLINK } from '../lib/runners.mjs';

const { values } = parseArgs({ options: {
  'skip-tests': { type: 'boolean' },
  status: { type: 'boolean' }, 'relay-first': { type: 'boolean' }, 'rebuild-native': { type: 'boolean' },
  'windows-run': { type: 'string' }, 'linux-run': { type: 'string' },
} });
const root = fileURLToPath(new URL('../../', import.meta.url));
const read = (cmd, ...args) => execFileSync(cmd, args, { cwd: root, encoding: 'utf8' }).trim();
const [, version, code] = readFileSync(join(root, 'pubspec.yaml'), 'utf8').match(/^version:\s*([0-9.]+)\+(\d+)/m);
const file = join(root, 'build', 'releases', version + '.json');
const source = read('git', 'rev-parse', 'HEAD');
if (!values.status) claimRelease(join(root, 'build/releases'));
const existing = existsSync(file);
const record = existing ? JSON.parse(readFileSync(file)) : {
  version, source, build: Number(code), relayFirst: !!values['relay-first'], runs: {}, stages: {}, feeds: {},
};
const names = Object.keys(feeds);
const live = Object.fromEntries(await Promise.all(names.map(async name => [name, await readFeed(name)])));
if (values.status) {
  for (const name of names) {
    const id = record.runs[name];
    const result = id ? read('gh', 'run', 'view', id, '--repo', UPLINK, '--json', 'status,conclusion', '--jq', 'if .status == "completed" then .conclusion else .status end') : '';
    const lag = result === 'success' && live[name].version !== version;
    const stage = record.stages[name]?.step;
    console.log([name, 'live', live[name].version, stage !== 'live' && stage, id, result,
      lag && 'ready to publish'].filter(Boolean).join(' '));
  }
  process.exit(0);
}
if (record.source !== source || record.build !== Number(code) || record.version !== version) throw new Error('Resume in the original release checkout');
if (read('git', 'status', '--porcelain', '--untracked-files=no')) throw new Error('The release checkout has tracked changes');
requireNotes(root, version, [], message => { throw new Error(message); });
if (!existing && names.some(n => live[n].version === version)) throw new Error('This version is already underway. Use its original release record.');
if (existing && values['relay-first'] && !record.relayFirst) throw new Error('Relay ordering must be selected before starting the release');
for (const n of ['windows', 'linux']) {
  const id = values[n + '-run'];
  if (id && !/^\d+$/.test(id)) throw new Error('Invalid run number');
  if (id) record.runs[n] = id;
}
const save = () => {
  writeFileSync(file + '.new', JSON.stringify(record, null, 2) + '\n');
  renameSync(file + '.new', file);
};
const step = (name, text) => {
  const event = { step: text, at: new Date().toISOString() };
  record.stages[name] = event;
  (record.timeline ??= []).push({ name, ...event });
  save();
};
// Two `flutter test`s at once in one folder lose each other's native assets, so each platform's guard tests wait for the
// last one's.
let guards = Promise.resolve();
function script(name, tool, args = [], guarded = () => {}) {
  step(name, tool);
  const child = spawn(process.execPath, [join(root, 'tool/release', tool + '.mjs'), ...args], { cwd: root, stdio: ['ignore', 'pipe', 'inherit'] });
  const output = createInterface({ input: child.stdout });
  output.on('line', line => {
    console.log('[' + name + ']', line);
    if (line.startsWith('> ')) step(name, line.slice(2));
    if (line.includes('the guard tests pass')) guarded();
    const run = line.match(/^  run (\d+) at ([a-f0-9]{40})$/);
    if (run && ['windows', 'linux'].includes(name)) {
      record.runs[name] = run[1];
      step(name, 'waiting for CI');
    }
  });
  return new Promise((resolve, reject) => {
    child.on('error', reject);
    child.on('close', status => (guarded(), status) === 0 ? resolve() : reject(new Error(name + ' failed at ' + record.stages[name].step)));
  });
}

const pending = names.filter(n => !verifyFeed(record, n, live[n]));
if (record.public && record.public !== source) throw new Error('Release record points at a different source.');
if (verifyReleaseSource(root) !== source) throw new Error('The release checkout changed.');
(record.securityRuns ??= []).push(checkReleaseSecurity(root, source));
record.public = source;
step('source', 'verified');
if (record.relayFirst && !record.relaysReady) {
  await script('regions', 'deploy-relays', ['--deploy']);
  await script('primary', 'deploy-relays', ['--deploy', '--primary']);
  record.relaysReady = true;
  save();
}
const github = ['--record', file, '--target', record.public];
// Explicitly skip Flutter test suites for this invocation only. Source,
// dependency, signing, notarization and publication checks still run.
const skipTests = values['skip-tests'] === true;
const tests = skipTests ? ['--skip-tests'] : [];
if (skipTests) step('tests', 'Flutter tests skipped by request');
const common = ['--no-source', '--no-github', '--keep-connection'];
let draft = Promise.resolve();
async function release(name) {
  if (pending.includes(name)) {
    let guarded = () => {};
    if (!skipTests && ['android', 'mac', 'web'].includes(name)) {
      const before = guards;
      guards = new Promise(resolve => guarded = resolve);
      await before;
    }
    if (name === 'android') await script(name, 'release', [...common, ...tests, '--no-web'], guarded);
    else if (name === 'mac') await script(name, 'release-mac', [...common, ...tests, '--notarize', '--publish'], guarded);
    else if (name === 'web') await script(name, 'release-web', ['--keep-connection', '--app-only', ...tests]);
    else {
      const id = record.runs[name];
      await script(name, 'release-' + name, [...common, '--on', 'uplink', '--sha', record.public,
        ...(id ? ['--run', id] : []), ...(values['rebuild-native'] ? ['--rebuild-native'] : [])]);
    }
    live[name] = await readFeed(name);
  }
  if (!verifyFeed(record, name, live[name])) throw new Error(name + ' is still behind');
  record.feeds[feeds[name]] = live[name];
  step(name, 'live');
  if (name !== 'web' && pending.includes(name)) {
    draft = draft.then(() => script('github', 'release-github', [...github, '--draft']));
    await draft;
  }
}
// Without serialized guards, give the two local native builds the first
// slots. Remote builders can run alongside them. Start web as a slot frees up.
const jobs = new Map();
for (const name of names) {
  if (skipTests && name === 'web') continue;
  jobs.set(name, release(name));
}
if (skipTests && names.includes('web')) {
  const native = ['mac', 'android'].filter(n => pending.includes(n)).map(n => jobs.get(n));
  const slot = native.length ? Promise.race(native) : Promise.resolve();
  // Each native job's result is collected below, even if it failed first.
  jobs.set('web', slot.then(() => release('web'), () => release('web')));
}
const results = await Promise.allSettled(jobs.values());
const errors = results.filter(r => r.status === 'rejected').map(r => r.reason);
if (errors.length) throw new AggregateError(errors, 'Release incomplete. Resume using ' + file);
await script('site', 'release-site-versions', ['--keep-connection']);
step('site', 'live');
await script('github', 'release-github', github);
step('github', 'published');
console.log('Release record', file);
