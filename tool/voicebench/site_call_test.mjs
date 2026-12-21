// The home page's calls (apps/website/public/call.js) end to end:
//
//   PLAYWRIGHT=<path to playwright's index.mjs> node tool/voicebench/site_call_test.mjs [--shots <folder>]
//
// The site from this folder, and Chromium pages with a made-up microphone, through the relay the site uses (its TURN
// server is what is tried: every connection here goes through it). Each run is a call of its own under a new code.
// Everyone's calls share that server's 1,000 places, and a run takes 30: run it once, not over and over.
import { createServer } from 'node:http';
import { readFileSync, existsSync } from 'node:fs';
import { join, dirname, extname } from 'node:path';
import { fileURLToPath } from 'node:url';
import assert from 'node:assert/strict';

const site = join(dirname(fileURLToPath(import.meta.url)), '../../apps/website/public');
const shots = process.argv.includes('--shots') ? process.argv[process.argv.indexOf('--shots') + 1] : null;
const { chromium } = await import(process.env.PLAYWRIGHT ?? 'playwright');
const types = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.svg': 'image/svg+xml', '.webp': 'image/webp' };
const server = createServer((req, res) => {
  let path = decodeURIComponent(new URL(req.url, 'http://x').pathname);
  if (path.endsWith('/')) path += 'index.html';
  const file = join(site, path);
  if (!file.startsWith(site) || !existsSync(file)) { res.statusCode = 404; return res.end(); }
  res.setHeader('content-type', types[extname(file)] ?? 'application/octet-stream');
  res.end(readFileSync(file));
}).listen(0, '127.0.0.1');
await new Promise((r) => server.on('listening', r));
const home = `http://127.0.0.1:${server.address().port}/`;
const browser = await chromium.launch({ args: ['--use-fake-ui-for-media-stream', '--use-fake-device-for-media-stream', '--autoplay-policy=no-user-gesture-required'] });
let failed = false;

async function person(name, url = home, size = { width: 1280, height: 900 }) {
  const ctx = await browser.newContext({ permissions: ['microphone', 'clipboard-read', 'clipboard-write'], viewport: size });
  const p = await ctx.newPage();
  p.on('pageerror', (e) => { console.log('page error:', e.message); failed = true; });
  // The hero's chat is a real one with people in it: not opened here.
  await p.route('**/sdk/uplink-chat.js', (r) => r.abort());
  // Nor the 3D pictures: drawn without a graphics card they hold each page up for ten seconds, past the relay's wait.
  await p.route(/\/(hero3d|calls3d)\.js/, (r) => r.abort());
  await p.goto(url, { waitUntil: 'domcontentloaded' });
  await p.waitForFunction(() => window.uplinkCall);
  if (name) await p.fill('#call-name', name);
  return p;
}
const names = (p) => p.evaluate(() => [...document.querySelectorAll('#call-people b')].map((b) => b.textContent));
const inCall = (p, n) => p.waitForFunction((n) => document.querySelectorAll('#call-people li').length === n && [...document.querySelectorAll('#call-people small')].every((s) => s.textContent === 'Connected' || s.textContent === 'You' || s.textContent === 'Muted'), n, { timeout: 30000 });
const ways = (p) => p.evaluate(async () => {
  const out = [];
  for (const pc of window.uplinkCall().peers.values()) {
    const all = new Map([...(await pc.getStats()).entries()]);
    let heard = 0, way = '';
    for (const s of all.values()) {
      if (s.type === 'inbound-rtp' && s.kind === 'audio') heard = s.bytesReceived;
      if (s.type === 'transport' && s.selectedCandidatePairId) { const pair = all.get(s.selectedCandidatePairId); way = all.get(pair.localCandidateId).candidateType + '/' + all.get(pair.remoteCandidateId).candidateType; }
    }
    out.push({ heard, way });
  }
  return out;
});

try {
  const a = await person('Alex');
  assert.equal(await a.evaluate(() => window.uplinkCall()), null);
  await a.click('#call-start');
  await a.waitForFunction(() => document.getElementById('call').dataset.state === 'call', null, { timeout: 30000 });
  const code = await a.textContent('#call-said');
  assert.match(code, /^[0-9A-Z]{4}-[0-9A-Z]{4}-[0-9A-Z]{4}$/);
  await a.click('#call-copy-link');
  const link = await a.evaluate(() => navigator.clipboard.readText());
  assert.equal(link, home + '#call=' + code);
  console.log('ok a call starts, with a code and a link');

  const b = await person('Maya');
  await b.fill('#call-code', code.toLowerCase().replaceAll('-', ' '));
  await b.click('#call-join button');
  await Promise.all([inCall(a, 2), inCall(b, 2)]);
  assert.deepEqual(await names(a), ['Alex', 'Maya']);
  await a.waitForTimeout(3000);
  for (const p of [a, b]) { const [w] = await ways(p); assert.ok(w.heard > 20000, 'no sound: ' + JSON.stringify(w)); assert.match(w.way, /^relay\/(relay|prflx)$/); }
  console.log('ok joined by its code; sound both ways, through the relay only', JSON.stringify(await ways(a)));
  await b.waitForFunction(() => document.querySelector('#call-people li:nth-child(2).is-talking'), null, { timeout: 10000 });
  const told = await b.evaluate(() => [...window.uplinkCall().peers.values()].map((pc) => pc.remoteDescription.sdp).join('\n').split('\n').filter((l) => /^a=candidate/.test(l)));
  for (const l of told) { assert.match(l, / typ relay/); assert.ok(!/raddr (?!0\.0\.0\.0)/.test(l), l); }
  console.log(`ok whoever talks is ringed; ${told.length} ways told, none with an address of theirs`);

  await a.click('#call-mute');
  await b.waitForFunction(() => document.querySelector('#call-people li:nth-child(2) small').textContent === 'Muted');
  await a.click('#call-mute');
  console.log('ok muting shows to the other');

  const c = await person('', link);
  await c.waitForFunction(() => /2 people are in this call/.test(document.getElementById('call-here').textContent), null, { timeout: 20000 });
  if (shots) await c.screenshot({ path: join(shots, 'call-invited.png') });
  await c.fill('#call-name', 'shithead');
  await c.click('#call-enter');
  assert.match(await c.textContent('#call-note'), /another name/);
  await c.fill('#call-name', '');
  await c.click('#call-enter');
  await Promise.all([a, b, c].map((p) => inCall(p, 3)));
  assert.equal(await c.evaluate(() => location.hash), '');
  assert.ok((await names(a)).includes('Guest'));
  console.log('ok a link opens the call, says who is in it, refuses a foul name, and joins; the code leaves the address bar');
  if (shots) await a.locator('#call').screenshot({ path: join(shots, 'call-three.png') });

  const more = [];
  for (const n of ['Sam', 'Jo', 'Kim']) { const p = await person(n, link); more.push(p); await p.click('#call-enter'); await p.waitForFunction(() => document.getElementById('call').dataset.state === 'call', null, { timeout: 30000 }); }
  await Promise.all([a, b, c, ...more].map((p) => inCall(p, 6)));
  await a.waitForTimeout(3000);
  const six = await ways(a);
  assert.ok(six.length === 5 && six.every((w) => w.heard > 5000), JSON.stringify(six));
  console.log('ok six at once, everyone heard');
  const seventh = await person('Seven');
  await seventh.fill('#call-code', code);
  await seventh.click('#call-join button');
  await seventh.waitForFunction(() => /This call is full/.test(document.getElementById('call-note').textContent), null, { timeout: 20000 });
  assert.equal(await seventh.evaluate(() => document.getElementById('call').dataset.state), 'start');
  await seventh.waitForTimeout(1000);
  assert.equal((await names(a)).length, 6);
  console.log('ok a seventh is told it is full');

  await b.click('#call-leave');
  await inCall(a, 5);
  await b.click('#call-again');
  await Promise.all([inCall(a, 6), inCall(b, 6)]);
  await c.close();
  await inCall(a, 5);
  console.log('ok leaving, coming back, and a closed page all show');

  const wrong = await person('Wrong', home + '#call=AAAA-AAAA');
  assert.match(await wrong.textContent('#call-note'), /isn’t right/);
  console.log('ok a wrong code says so');
} catch (e) {
  failed = true;
  console.log('x', e.message);
  // How each one stands, to see whom it hung on.
  for (const c of browser.contexts()) for (const p of c.pages()) {
    console.log(await p.evaluate(() => {
      const call = window.uplinkCall(), d = document;
      return [d.getElementById('call').dataset.state, call?.name, call?.hub.me.id.slice(0, 4), d.getElementById('call-note').textContent,
        ...[...(call?.members.keys() ?? [])].map((id) => { const pc = call.peers.get(id); return [id.slice(0, 4), call.members.get(id).name, pc?.connectionState, pc?.signalingState, pc?.iceGatheringState, call.offered.has(id) ? 'offered' : 'answers', call.retried.has(id) ? 'retried' : ''].join(' '); })].join(' | ');
    }).catch((e) => e.message));
  }
}
// Everyone leaves properly: a place in the TURN server is held for ten minutes where a browser is only shut.
for (const c of browser.contexts()) for (const p of c.pages()) await p.evaluate(() => document.getElementById('call').dataset.state === 'call' && document.getElementById('call-leave').click()).catch(() => {});
await new Promise((r) => setTimeout(r, 1500));
await browser.close();
server.close();
console.log(failed ? 'FAILED' : 'all passed');
process.exit(failed ? 1 : 0);
