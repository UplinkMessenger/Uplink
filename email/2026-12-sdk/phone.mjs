// Photographs the home page's live phone for draw.cjs (phone.png, see-through round it): the site's own page and the SDK's
// own element, in a space made here with lines of our own in it, since the real one holds visitors' words. Run from the
// repository's top, with the uplink-sdk checkout beside it built (js/dist); it uses the live relay:
//
//   PW=<a node_modules folder>/playwright/index.mjs node email/2026-12-sdk/phone.mjs
//
import http from 'node:http'; import fs from 'node:fs'; import path from 'node:path'; import { fileURLToPath } from 'node:url';
const HERE = path.dirname(fileURLToPath(import.meta.url)), SITE = path.resolve(HERE, '../../site');
const { Hub, Keys, Space, SpaceChat } = await import(path.resolve(HERE, '../../../uplink-sdk/js/dist/index.js'));
const { chromium } = await import(process.env.PW);
const LINES = [['Priya', 'Hello from the browser 👋'], ['Mara', 'Wait, this chat is on a website?'], ['Theo', 'One tag. No backend.'], ['Priya', 'Sealed end to end, too'], ['Mara', 'Adding it to my game tonight']];

const space = Space.create('Website', Keys.generate());
const people = {};
for (const [who, text] of LINES) {
  if (!people[who]) { const hub = await Hub.connect('wss://satellite.im/hub', Keys.generate(), who); people[who] = { hub, chat: await SpaceChat.open(hub, space, who) }; }
  await people[who].chat.send(text);
  await new Promise((r) => setTimeout(r, 300));
}

const T = { js: 'text/javascript', css: 'text/css', html: 'text/html', svg: 'image/svg+xml', json: 'application/json' };
const server = http.createServer((q, r) => {
  let f = path.join(SITE, decodeURIComponent(new URL(q.url, 'http://x').pathname));
  if (f.endsWith('/')) f += 'index.html';
  fs.readFile(f, (e, d) => {
    r.writeHead(e ? 404 : 200, { 'content-type': T[f.split('.').pop()] ?? 'application/octet-stream' });
    r.end(f === path.join(SITE, 'index.html') ? String(d).replace(/data-space="[^"]*"/, `data-space="${space.link}"`).replace('data-circle="Alpha Testers"', 'data-circle="Your site"') : d);
  });
}).listen(0, '127.0.0.1');
await new Promise((r) => server.on('listening', r));

const browser = await chromium.launch({ args: ['--use-gl=angle', '--use-angle=metal', '--ignore-gpu-blocklist'] });
const page = await browser.newPage({ viewport: { width: 1440, height: 1000 }, deviceScaleFactor: 2, colorScheme: 'dark' });
await page.addInitScript(() => localStorage.setItem('uplink-hero:name', 'You'));
await page.goto(`http://127.0.0.1:${server.address().port}/`);
await page.waitForFunction((n) => document.querySelectorAll('#hc-list .gm-msg').length >= n, LINES.length, { timeout: 60000 });
await page.waitForTimeout(6000);
await page.addStyleTag({ content: `html, body, body * { background-color: transparent; } *, *::before, *::after { animation: none !important; }
  body *:not(:has(#stage)):not(#stage):not(#stage *) { visibility: hidden !important; } .hero-fit, .hero-live { display: none !important; }
  html, body, :has(#stage) { background: transparent !important; } :has(> #stage)::before, :has(> #stage)::after, #stage::before, #stage::after { display: none !important; }` });
await page.evaluate(() => { document.getElementById('stage').classList.remove('is-calling'); document.querySelector('#hc-quick').hidden = true; });
await page.waitForTimeout(1500);
await page.locator('#stage').screenshot({ path: path.join(HERE, 'phone.png'), omitBackground: true });
await browser.close(); server.close(); for (const p of Object.values(people)) p.hub.close?.(); process.exit(0);
