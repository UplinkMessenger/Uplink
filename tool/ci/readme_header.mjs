// One report, one inventory, no historical pass data or raw failure messages.
import assert from 'node:assert/strict';
import { readFileSync, mkdirSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { draw, totals } from '../../website/public/tests/banner.mjs';

const labels = {
  relays:'Relay mesh', live_relays:'Fleet delivery', relay_journey:'Friend journeys',
  network:'Networking', network_tor:'Tor', relay_media_browser:'Browser calls',
  chain:'Monad mainnet', circles:'Circles', circles_messages:'Circle chat',
  circles_roles:'Roles', circles_paid:'Paid Circles', friends_dm:'Direct messages',
  friends_own_devices:'Device sync', notes:'Notes', me_directory:'Usernames',
  market:'Marketplace', automod:'Moderation', automod_sdk:'Moderation SDK',
  web_space_sdk:'Web SDK', files:'Files', files_fleet:'File transfers',
};

export function summarize(manifest, result, run, sha) {
  assert.match(run, /^\d+$/);
  assert.match(sha, /^[a-f0-9]{40}$/);
  const ended = new Date(result.ended).toISOString();
  const relays = new Set(result.relays).size;
  assert.ok(relays && relays === result.relays.length);
  const key = (file,name) => JSON.stringify([file,name]);
  const results = new Map();
  const loadFailures = new Set();
  for (const t of result.tests) {
    // Flutter reports a suite load failure as a synthetic case. Leave its
    // named cases missing and the report red, without publishing log text.
    if (t.outcome === 'failed' && Object.hasOwn(manifest,t.file) && t.name === 'loading ' + t.file) {
      assert.ok(!loadFailures.has(t.file) && !Object.hasOwn(result.deferred,t.file), 'Invalid suite load failure');
      loadFailures.add(t.file);
      continue;
    }
    const id = key(t.file,t.name);
    assert.ok(!results.has(id) && !t.hidden, 'Duplicate or hidden live case');
    results.set(id,t.outcome === 'passed' ? 'passed' : t.outcome === 'failed' ? 'failed' : 'missing');
  }
  const deferred = new Map(Object.entries(result.deferred));
  for (const file of loadFailures) {
    assert.ok(!manifest[file].some(name => results.has(key(file,name))), 'Cases ran in a failed suite');
  }
  const rows = Object.entries(manifest).map(([file,names]) => {
    const label = labels[file.split('/').pop().replace(/(_live)?_test\.dart$/,'')];
    assert.ok(label && names.length && names.length === new Set(names).size, 'Check the test inventory and labels');
    const skipped = deferred.has(file);
    if (skipped) {
      assert.equal(deferred.get(file), names.length);
      deferred.delete(file);
    }
    const cases = names.map(name => {
      const id = key(file,name);
      if (skipped) assert.ok(!results.has(id), 'Deferred case also executed');
      const state = skipped ? 'deferred' : results.get(id) ?? 'missing';
      results.delete(id);
      return {name,state};
    });
    return {label,cases};
  });
  assert.equal(results.size + deferred.size, 0, 'Unexpected cases or deferred suites');
  const order = Object.values(labels);
  rows.sort((a,b)=>order.indexOf(a.label)-order.indexOf(b.label));
  const counts = totals(rows);
  assert.equal(counts.passed, result.passed);
  assert.equal(counts.passed + counts.failed + counts.missing, result.expected);
  const ok = result.selectedPassed === true && !result.issues.length && !counts.failed && !counts.missing;
  return {run, sha, ended, relays, ok, rows};
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [resultPath, out, inventory = 'tool/ci/live_cases.json'] = process.argv.slice(2);
  const json = file => JSON.parse(readFileSync(file,'utf8'));
  const report = summarize(json(inventory), json(resultPath), process.env.GITHUB_RUN_ID, process.env.GITHUB_SHA);
  mkdirSync(out,{recursive:true});
  for (const suffix of ['', '-mobile']) {
    const bg = readFileSync('website/public/tests/sky'+suffix+'.webp').toString('base64');
    writeFileSync(join(out,'uplink'+suffix+'.svg'),draw(report,'data:image/webp;base64,'+bg,!!suffix));
  }
  writeFileSync(join(out,'latest.json'), JSON.stringify(report)+'\n');
  console.log(report.ended, totals(report.rows));
}
