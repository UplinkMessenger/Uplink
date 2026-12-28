// The pictures of each companion repository's latest CI run (tool/ci/project_status.mjs): which run counts as the
// latest, which reports are refused, and that the website draws the same picture. And every public repository has a badge
// for its own workflow (tool/ci/website_badges.mjs). Reads website/ (make website). Run with node --test.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { projects, drawProject, status, projectAsset, projectName } from '../../website/public/tests/projects.mjs';
import { badges } from './website_badges.mjs';
import { latest, summarize, render, previousReport } from './project_status.mjs';

const read = file => readFileSync(new URL('../../' + file, import.meta.url), 'utf8');
const repo = 'sdk';
const run = {
  id: 123, status: 'completed', head_branch: 'main', event: 'push', conclusion: 'success',
  head_sha: 'a'.repeat(40), updated_at: '2026-12-12T00:00:00Z',
};
const job = {
  run_id: run.id, head_sha: run.head_sha, name: 'web', conclusion: 'success', status: 'completed',
  steps: ['Set up job', 'Run actions/checkout@' + run.head_sha, 'Run npm test', 'Post cache', 'Complete job']
    .map(name => ({ name, conclusion: 'success' })),
};
const background = 'data:image/webp;base64,AAAA';

test('the site and publisher render the same image for every project', t => {
  const out = mkdtempSync(join(tmpdir(), 'project-status-'));
  t.after(() => rmSync(out, { recursive:true, force:true }));
  for (const name of Object.keys(projects)) {
    const report = summarize(name, run, [job]);
    assert.deepEqual(report.rows[0].cases, [{ name:'npm test', state:'passed' }]);
    render(out, report);
    const data = JSON.parse(readFileSync(join(out, name + '.json')));
    const bytes = readFileSync(new URL('../../website/public/tests/projects/' + projectAsset(name) + '.webp', import.meta.url));
    assert.equal(bytes.toString('ascii', 8, 12), 'WEBP');
    const original = projectAsset(name);
    assert.equal(projectName(name), name);
    assert.equal(projectName(original), name);
    assert.equal(JSON.parse(readFileSync(join(out, original + '.json'))).repo, original);
    assert.deepEqual(readFileSync(join(out, original + '.svg')), readFileSync(join(out, name + '.svg')));
    if (original !== name) {
      rmSync(join(out, name + '.json'));
      assert.deepEqual(previousReport(out, name), data);
    }
    assert.equal(readFileSync(join(out, name + '.svg'), 'utf8'),
      drawProject(data, 'data:image/webp;base64,' + bytes.toString('base64')));
  }
});

test('workflow status takes precedence over all visible steps', () => {
  for (const conclusion of ['failure','cancelled','timed_out','action_required']) {
    const report = summarize(repo, { ...run, conclusion }, [job]);
    assert.notEqual(status(report)[0], 'Passed');
    assert.doesNotMatch(drawProject(report, background), /CI · Passed/);
  }
  const steps = [
    { ...job.steps[1], conclusion:'failure' }, { name:'<script>', conclusion:'skipped' },
    { name:'other', conclusion:'cancelled' },
  ];
  const report = summarize(repo, { ...run, conclusion:'failure' }, [{ ...job, name:'<script>', steps }]);
  assert.deepEqual(report.rows[0].cases.map(c => c.state), ['failed','deferred','missing']);
  assert.doesNotMatch(drawProject(report, background), /script/);
  assert.match(drawProject(report, background), /0\/3 steps passed/);
});

test('reject incomplete reports, unrelated commits and untrusted SVG input', () => {
  assert.throws(() => summarize(repo, run, []));
  assert.throws(() => summarize(repo, run, [{ ...job, head_sha:'b'.repeat(40) }]));
  assert.throws(() => summarize(repo, { ...run, event:'pull_request' }, [job]));
  assert.throws(() => summarize(repo, { ...run, head_branch:'test' }, [job]));
  assert.throws(() => summarize('__proto__', run, [job]));
  const data = summarize(repo, run, [job]);
  assert.throws(() => drawProject({ ...data, sha:'<a>' }, background));
  assert.throws(() => drawProject(data, 'https://example.org'));
});

test('query the correct workflow, handle pagination, reruns and stale responses', async () => {
  const paths = [];
  const get = async path => {
    paths.push(path);
    if (path.includes('workflows/')) return { workflow_runs:[run] };
    return { total_count:2, jobs:[{ ...job, name:path.endsWith('=1') ? 'z' : 'a' }] };
  };
  const report = await latest(repo, undefined, get);
  assert.equal(paths[0], 'sdk/actions/workflows/test.yml/runs?branch=main&event=push&status=completed&per_page=1');
  assert.equal(paths.length, 3);
  assert.deepEqual(report.rows.map(r => r.label), ['a','z']);
  assert.equal(await latest(repo, report, get), report);
  assert.equal((await latest(repo, { ...report, run:'124' }, get)).run, '124');
  assert.equal(paths.length, 5);
  const update = await latest(repo, { ...report, ended:'2026-12-11T00:00:00Z' }, get);
  assert.equal(update.ended, '2026-12-12T00:00:00.000Z');
  assert.equal(paths.length, 8);
});

test('expired runs preserve the actual result only for the same project and main tip', async () => {
  const report = summarize(repo, { ...run, conclusion:'failure' }, [job]);
  const expired = async path => {
    if (path.includes('/workflows/')) return { workflow_runs:[] };
    assert.equal(path, 'sdk/git/ref/heads/main');
    return { object:{ type:'commit', sha:run.head_sha } };
  };
  assert.equal(await latest(repo, report, expired), report);
  for (const old of [undefined, { ...report, repo:'unity' }, { ...report, sha:'b'.repeat(40) }]) {
    await assert.rejects(latest(repo, old, expired), /No completed push/);
  }
  await assert.rejects(latest(repo, report, async () => { throw Error('GitHub HTTP 503'); }), /HTTP 503/);
});

test('old project links resolve only for renamed repositories', () => {
  assert.equal(projectName('uplink-sdk'), 'sdk');
  for (const key of ['uplink-team-plugins', 'uplink-glacier-flutter', '../sdk', 'constructor', null]) {
    assert.equal(projectName(key), null);
  }
});

test('every public project has a main-branch badge linked to its own workflow', () => {
  const workflows = {
    'Uplink': 'pr-ci.yml',
    'docs': 'ci.yml',
    'sdk': 'test.yml',
    'unity': 'ci.yml',
    'unreal': 'ci.yml',
    'core': 'test.yml',
    'crypto': 'test.yml',
    'bridges': 'check.yml',
    'keys-extension': 'check.yml',
    'relay': 'tests.yml',
    'glacier-flutter': 'test.yml',
    'team-plugins': 'check.yml',
    'plugins': 'ci.yml',
    'plugin-kit': 'test.yml',
    'notes': 'test.yml',
    'icons': 'test.yml',
    'routes': 'test.yml',
    'voice': 'test.yml',
    'p2p': 'test.yml',
    'voicefx': 'test.yml'
  };
  const readme = read('README.md');
  const companions = Object.fromEntries(Object.entries(projects).map(([key, item]) => [key, item.workflow]));
  assert.deepEqual({ Uplink: workflows.Uplink, ...companions }, workflows);
  const section = readme.split('## CI status\n')[1].split('\n## ')[0];
  const seen = [];
  for (const [, image, target] of section.matchAll(/\[!\[[^\]]+\]\(([^)]+)\)\]\(([^)]+)\)/g)) {
    const { pathname, origin, search } = new URL(image);
    assert.equal(origin, 'https://uplinkmessenger.com');
    assert.equal(search, '');
    const [, key] = pathname.match(/^\/ci-badges\/([\w-]+)\.svg$/);
    const { repo, workflow: file, label } = badges[key];
    assert.ok(section.includes('![' + label + '](' + image + ')'));
    assert.equal(target, 'https://github.com/UplinkMessenger/' + repo + '/actions/workflows/' + file + '?query=branch%3Amain');
    if (repo === 'Uplink') assert.ok(read('.github/workflows/' + file));
    seen.push(repo + '/' + file);
  }
  const expected = Object.entries(workflows).map(([repo, file]) => repo + '/' + file);
  assert.deepEqual(seen.sort(), [...expected, 'Uplink/live-relays.yml'].sort());
});
