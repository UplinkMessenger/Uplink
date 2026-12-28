// Public workflow metadata only. Never fetch logs, artifacts or project code.
import { readFileSync, writeFileSync, mkdirSync, existsSync } from 'node:fs';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { projects, drawProject, projectAsset } from '../../website/public/tests/projects.mjs';

function state(conclusion) {
  if (conclusion === 'success') return 'passed';
  if (conclusion === 'skipped') return 'deferred';
  if (['cancelled', 'neutral', 'stale', null].includes(conclusion)) return 'missing';
  return 'failed';
}

export function summarize(repo, run, jobs) {
  if (!Object.hasOwn(projects, repo) || run.status !== 'completed' ||
      run.head_branch !== 'main' || run.event !== 'push' || !Number.isSafeInteger(run.id) ||
      !/^[a-f0-9]{40}$/.test(run.head_sha) || !run.conclusion || !jobs.length) {
    throw Error('Expected a completed main push with jobs');
  }
  const rows = jobs.map(job => {
    if (job.run_id !== run.id || job.head_sha !== run.head_sha || job.status !== 'completed') {
      throw Error('Mismatched job');
    }
    const cases = (job.steps ?? [])
      .filter(s => !/^(Set up job$|Complete job$|Post )/.test(s.name))
      .filter(s => !/^Run [\w.-]+\/[\w.-]+@[0-9a-f]{40}$/.test(s.name) || s.conclusion !== 'success')
      .map(s => ({ name: s.name.replace(/^Run /, ''), state: state(s.conclusion) }));
    return { label: job.name, cases, state: state(job.conclusion) };
  }).sort((a, b) => a.label.localeCompare(b.label, 'en'));
  return { repo, run: String(run.id), sha: run.head_sha, ended: new Date(run.updated_at).toISOString(),
    conclusion: run.conclusion, rows };
}

async function request(route) {
  const headers = { Accept: 'application/vnd.github+json' };
  if (process.env.GH_TOKEN) headers.Authorization = 'Bearer ' + process.env.GH_TOKEN;
  const get = () => fetch('https://api.github.com/repos/UplinkMessenger/' + route,
    { headers, signal: AbortSignal.timeout(20000), redirect: 'error' });
  let response = await get();
  // A workflow token is scoped to its own repo. Other public repos can
  // still serve these endpoints without authentication.
  if (headers.Authorization && [403, 404].includes(response.status)) {
    delete headers.Authorization;
    response = await get();
  }
  if (!response.ok) throw Error('GitHub HTTP ' + response.status);
  return response.json();
}

export async function latest(repo, previous, get = request) {
  const prefix = repo + '/actions/';
  const path = 'workflows/' + projects[repo].workflow + '/runs?branch=main&event=push&status=completed&per_page=1';
  const [run] = (await get(prefix + path)).workflow_runs;
  if (!run) {
    // GitHub expires old runs even for projects with an unchanged default
    // branch. Keep the original result and its date only for that exact tip.
    if (previous?.repo === repo && /^[a-f0-9]{40}$/.test(previous.sha)) {
      const tip = await get(repo + '/git/ref/heads/main');
      if (tip.object?.type === 'commit' && tip.object.sha === previous.sha) return previous;
    }
    throw Error('No completed push for the current main commit');
  }
  if (previous && (Number(previous.run) > run.id ||
      (previous.run === String(run.id) && Date.parse(previous.ended) >= Date.parse(run.updated_at)))) return previous;
  const jobs = [];
  for (let page = 1; ; page++) {
    const result = await get(prefix + 'runs/' + run.id + '/jobs?per_page=100&page=' + page);
    jobs.push(...result.jobs);
    if (jobs.length === result.total_count) break;
    if (!result.jobs.length || page >= 10) throw Error('Incomplete job list');
  }
  return summarize(repo, run, jobs);
}

export function previousReport(dir, repo) {
  for (const key of new Set([repo, projectAsset(repo)])) {
    const file = join(dir, key + '.json');
    if (!existsSync(file)) continue;
    const data = JSON.parse(readFileSync(file, 'utf8'));
    if (data.repo !== key) throw Error('Unexpected report');
    return { ...data, repo };
  }
}

export function render(dir, report) {
  const repo = report.repo;
  if (!Object.hasOwn(projects, repo)) throw Error('Unknown repository');
  const art = readFileSync(new URL('../../website/public/tests/projects/' + projectAsset(repo) + '.webp', import.meta.url));
  const svg = drawProject(report, 'data:image/webp;base64,' + art.toString('base64'));
  for (const key of new Set([repo, projectAsset(repo)])) {
    writeFileSync(join(dir, key + '.json'), JSON.stringify({ ...report, repo: key }, null, 2) + '\n');
    writeFileSync(join(dir, key + '.svg'), svg);
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const dir = process.argv[2];
  mkdirSync(dir, { recursive: true });
  let failures = 0;
  for (const repo of Object.keys(projects)) {
    const old = previousReport(dir, repo);
    try {
      const report = await latest(repo, old);
      render(dir, report);
      console.log(repo, report.conclusion, report.sha.slice(0, 7));
    } catch (error) {
      console.warn(repo, error.message);
      if (!old || old.repo !== repo) throw error;
      render(dir, old);
      failures++;
    }
  }
  if (failures) {
    console.error('Retained the last report for ' + failures + ' projects.');
    process.exitCode = 2;
  }
}
