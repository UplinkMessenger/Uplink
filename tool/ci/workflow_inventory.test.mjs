import { projects } from '../../site/tests/projects.mjs';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

const root = new URL('../../', import.meta.url);
const read = file => readFileSync(new URL(file, root), 'utf8');

test('every public project has a main-branch badge linked to its own workflow', () => {
  const workflows = {
    'Uplink': 'pr-ci.yml',
    'uplink-docs': 'ci.yml',
    'uplink-sdk': 'test.yml',
    'uplink-unity': 'ci.yml',
    'uplink-unreal': 'ci.yml',
    'uplink-crypto': 'test.yml',
    'uplink-bridges': 'check.yml',
    'uplink-keys-extension': 'check.yml',
    'uplink-relay': 'tests.yml',
    'glacier-flutter': 'test.yml',
    'team-plugins': 'check.yml',
    'uplink-plugins': 'ci.yml',
    'uplink-plugin-kit': 'test.yml',
    'uplink-notes': 'test.yml',
    'uplink-icons': 'test.yml',
    'uplink-routes': 'test.yml',
    'uplink-voice': 'test.yml',
    'uplink-p2p': 'test.yml',
    'uplink-voicefx': 'test.yml'
  };
  const readme = read('README.md');
  const companions = Object.fromEntries(Object.entries(projects).map(([key, item]) => [key, item.workflow]));
  assert.deepEqual({ Uplink: workflows.Uplink, ...companions }, workflows);
  const section = readme.split('## CI status\n')[1].split('\n## ')[0];
  const seen = [];
  for (const [, image, target] of section.matchAll(/\[!\[[^\]]+\]\(([^)]+)\)\]\(([^)]+)\)/g)) {
    const { pathname, origin, search } = new URL(image);
    assert.equal(origin, 'https://github.com');
    assert.equal(search, '?branch=main');
    const [, repo, file] = pathname.match(/^\/UplinkMessenger\/([\w-]+)\/actions\/workflows\/([\w-]+\.yml)\/badge\.svg$/);
    assert.equal(target, origin + pathname.slice(0, -'/badge.svg'.length) + '?query=branch%3Amain');
    if (repo === 'Uplink') assert.ok(read('.github/workflows/' + file));
    seen.push(repo + '/' + file);
  }
  const expected = Object.entries(workflows).map(([repo, file]) => repo + '/' + file);
  assert.deepEqual(seen.sort(), [...expected, 'Uplink/live-relays.yml'].sort());
});

test('only pull requests cancel active runs so main can publish a complete report', () => {
  const offline = read('.github/workflows/pr-ci.yml');
  assert.ok(offline.includes("cancel-in-progress: ${{ github.event_name == 'pull_request' }}"));
  assert.ok(offline.includes('group: pr-ci-${{ github.event.pull_request.number || github.ref }}'));
});

test('public PR jobs stay offline and live CI uses the single-pass runner', () => {
  const offline = read('.github/workflows/pr-ci.yml');
  const live = read('.github/workflows/live-relays.yml');
  assert.doesNotMatch(offline, /live_once\.dart|UPLINK_LIVE:\s*['"]?1/);
  assert.doesNotMatch(live, /pull_request|live_e2e\.dart|continue-on-error/);
  assert.match(live, /dart tool\/ci\/live_once\.dart/);
  assert.match(live, /include_files:\s*\n\s+description: [^\n]+\n\s+type: boolean\s+default: true/);
  assert.ok(live.includes("INCLUDE_FILES: ${{ github.event_name == 'schedule' || github.event_name == 'release' || inputs.include_files }}"));
  assert.match(live, /args=\(--without-files\)\s+if \[\[ "\$INCLUDE_FILES" == true \]\]; then args=\(\); fi/);
  for (const path of ['offline_shard.dart', 'browser_tests.dart', 'quality/ui_coverage.dart', 'perf/compare.dart']) {
    assert.ok(offline.includes(path), path);
  }
});
