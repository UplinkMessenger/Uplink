// The README's banner of live tests (tool/ci/readme_header.mjs): a mark for every named test, skipped and missing ones
// never counted as passes, and a report that does not add up refused. Reads website/ (make website).
// Run with node --test.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { draw, totals } from '../../website/public/tests/banner.mjs';
import { summarize } from './readme_header.mjs';

const manifest = JSON.parse(readFileSync(new URL('./live_cases.json', import.meta.url)));
const all = Object.entries(manifest).flatMap(([file, names]) => names.map(name=>({file,name,outcome:'passed'})));
const files = Object.fromEntries(Object.entries(manifest)
  .filter(([file])=>file.includes('/files_')).map(([file,names])=>[file,names.length]));
function result(changes = {}) {
  return {tests:all, expected:all.length, passed:all.length, deferred:{}, selectedPassed:true, issues:[],
    ended:'2026-12-20T19:08:15.666Z', relays:['sea','syd'], ...changes};
}
const run = r => summarize(manifest,r,'123','a'.repeat(40));
const bg = 'data:image/webp;base64,YQ==';

test('both layouts draw a mark for each named case, independent of execution order',()=>{
  const report = run(result({tests:[...all].reverse()}));
  assert.equal(report.rows.length,Object.keys(manifest).length);
  assert.equal(totals(report.rows).passed,all.length);
  for (const mobile of [true,false]) {
    const svg = draw(report,bg,mobile);
    assert.equal((svg.match(/height="12" rx="2"/g) ?? []).length,all.length);
    assert.ok(svg.includes(all.length+' passed'));
    assert.ok(!svg.includes('deferred'));
    assert.ok(svg.includes('20 Dec 2026'));
  }
});

test('deferred files are never counted as passes or failures',()=>{
  const selected = all.filter(test=>!Object.hasOwn(files,test.file));
  const report = run(result({tests:selected,expected:selected.length,passed:selected.length,deferred:files}));
  assert.deepEqual(totals(report.rows),{passed:selected.length,failed:0,deferred:all.length-selected.length,missing:0});
});

test('individual failures, skipped and missing tests are distinct from passes',()=>{
  const failed = {...all[0],outcome:'failed',step:'private message'};
  const skipped = {...all[1],outcome:'skipped'};
  const report = run(result({tests:[failed,skipped,...all.slice(3)],passed:all.length-3,selectedPassed:false,issues:['private message']}));
  assert.deepEqual(totals(report.rows),{passed:all.length-3,failed:1,deferred:0,missing:2});
  const svg = draw(report,bg);
  assert.match(svg,/check run/);
  assert.match(svg,/1 failed/);
  assert.match(svg,/2 missing/);
  assert.ok(!JSON.stringify(report).includes('private message'));
  assert.equal(run(result({issues:['bad coverage']})).ok,false);
});

test('a browser suite that fails to load leaves its inventory missing and cannot turn green',()=>{
  const file = 'test/net/relay_media_browser_test.dart';
  const others = all.filter(t=>t.file !== file);
  const load = {file, name:'loading ' + file, outcome:'failed'};
  const failed = result({tests:[...others,load],passed:others.length});
  const report = run(failed);
  assert.equal(report.ok,false);
  assert.equal(totals(report.rows).missing,manifest[file].length);
  assert.throws(()=>run({...failed, tests:[...others,load,load]}));
  assert.throws(()=>run(result({tests:[...all,load]})));
  assert.throws(()=>run({...failed, tests:[...others,{...load,outcome:'passed'}]}));
});

test('reject inconsistent reports instead of publishing guessed results',()=>{
  for (const changes of [
    {passed:0}, {expected:1}, {deferred:files}, {deferred:{unknown:1}},
    {tests:[...all,all[0]]}, {tests:[...all,{...all[0],name:'unexpected'}]},
  ]) assert.throws(()=>run(result(changes)));
  assert.throws(()=>draw(run(result()),'https://invalid'));
});

test('README links to the generator and the two stable outputs',()=>{
  const readme=readFileSync(new URL('../../README.md',import.meta.url),'utf8');
  assert.ok(readme.includes('https://uplinkmessenger.com/tests/'));
  for (const file of ['uplink.svg','uplink-mobile.svg']) {
    assert.ok(readme.includes('https://raw.githubusercontent.com/UplinkMessenger/Uplink/readme-status/'+file));
  }
});
