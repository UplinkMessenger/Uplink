// Draws the pictures of the "Break Uplink!" emails into img/ (Matt, 2026-12-12: "make a few email htmls like we did
// before", for an email titled "break uplink!" that sends people to the phone on the website and reports the audit).
//
//   - phone.jpg: the live home page's hero with its phone, as the site shows it (uplinkmessenger.com).
//   - found-130.jpg and crash-test.jpg: two of the Break Uplink posts' pictures (../2026-12-break-uplink), made small.
//   - badge-*-<accent>.png and check-<accent>.png: the app's own icon kit as the site's leaning badges. No generated artwork.
//   - logo.png is copied from ../2026-12-stardust/img/logo.png.
//
//   PW=<a node_modules folder>/playwright node email/2026-12-break-email/draw.cjs
//
const fs = require('fs');
const path = require('path');
const { execFileSync } = require('child_process');
const { chromium } = require(process.env.PW || 'playwright');
const ROOT = path.resolve(__dirname, '../..'), OUT = path.join(__dirname, 'img');
fs.mkdirSync(OUT, { recursive: true });
const icons = {};
for (const f of ['packages/uplink_icons/lib/lucide.g.dart', 'packages/uplink_icons/lib/lucide_more.dart'])
  for (const m of fs.readFileSync(`${ROOT}/${f}`, 'utf8').matchAll(/LucideIcon\.phosphor\('([a-z0-9-]+)',\s*'([^']*)',\s*'([^']*)'\)/g))
    icons[m[1]] = { wash: m[2], line: m[3] };
const icon = (name) => { const i = icons[name]; if (!i) throw new Error('no icon ' + name); return `<svg class="ic" viewBox="0 0 256 256"><path d="${i.wash}" opacity=".25"/><path d="${i.line}"/></svg>`; };
const ACCENTS = { blue: '#5cc8ff', yellow: '#ffd23f', lime: '#d2ff4d' };
const BADGES = ['message-circle', 'phone', 'languages', 'smartphone', 'lock', 'shield', 'wifi', 'key-round', 'bug', 'search', 'hammer', 'triangle-alert', 'eye-off', 'users'];
const html = `<!doctype html><meta charset="utf-8"><style>
  body { margin: 0; background: transparent; } .row { display: flex; flex-wrap: wrap; gap: 40px; padding: 40px; } .ic { display: block; fill: currentColor; }
  .badge { display: inline-grid; place-items: center; width: 52px; height: 46px; }
  .badge > span { width: 42px; height: 42px; display: grid; place-items: center; border: 1.5px solid var(--a); border-radius: 5px; transform: skewX(-10deg); color: var(--a); background: color-mix(in srgb, var(--a) 13%, transparent); }
  .badge .ic { width: 23px; height: 23px; transform: skewX(10deg); } .small { display: inline-grid; place-items: center; width: 22px; height: 22px; color: var(--a); } .small .ic { width: 20px; height: 20px; }
</style><div class="row">${Object.entries(ACCENTS).map(([k, a]) => BADGES.filter((n) => icons[n]).map((n) => `<span class="badge" style="--a:${a}" id="badge-${n}-${k}"><span>${icon(n)}</span></span>`).join('') + `<span class="small" style="--a:${a}" id="check-${k}">${icon('circle-check')}</span>`).join('')}</div>`;
(async () => {
  const browser = await chromium.launch();
  const board = path.join(require('os').tmpdir(), 'uplink-email-break-board.html');
  fs.writeFileSync(board, html);
  const page = await (await browser.newContext({ viewport: { width: 900, height: 900 }, deviceScaleFactor: 2 })).newPage();
  await page.goto('file://' + board, { waitUntil: 'load' });
  for (const el of await page.locator('[id]').all()) { const id = await el.getAttribute('id'); if (id.startsWith('badge-') || id.startsWith('check-')) await el.screenshot({ path: `${OUT}/${id}.png`, omitBackground: true }); }
  fs.unlinkSync(board);
  // The live home page, its hero only, once its chat has come in.
  const site = await (await browser.newContext({ viewport: { width: 1280, height: 760 }, deviceScaleFactor: 2 })).newPage();
  await site.goto('https://uplinkmessenger.com/', { waitUntil: 'load' });
  await site.waitForTimeout(9000);
  await site.screenshot({ path: path.join(require('os').tmpdir(), 'uplink-hero.png') });
  await browser.close();
  execFileSync('sips', ['-s', 'format', 'jpeg', '-s', 'formatOptions', '85', '-Z', '1136', path.join(require('os').tmpdir(), 'uplink-hero.png'), '--out', `${OUT}/phone.jpg`], { stdio: 'ignore' });
  for (const [from, to] of [['09-find-130', 'found-130'], ['04-crash-test', 'crash-test']])
    execFileSync('sips', ['-s', 'format', 'jpeg', '-s', 'formatOptions', '85', '-Z', '1136', path.join(__dirname, `../2026-12-break-uplink/${from}.png`), '--out', `${OUT}/${to}.jpg`], { stdio: 'ignore' });
  fs.copyFileSync(path.join(__dirname, '../2026-12-stardust/img/logo.png'), `${OUT}/logo.png`);
  console.log('drawn into', OUT);
})();
