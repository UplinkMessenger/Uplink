// Draws the picture for the post on how Uplink uses iroh (iroh-x.png, 1600×900, X's 16:9), in the DeltaV picture's
// look (../2026-12-deltav/draw.cjs): the quiet starfield and violet glow, a planet's lit rim, the words on the left, pills
// and a button. The facts are the technical book's (docs-src/book-tech/chapters/34-other-routes-vpn.md, Direct). iroh has
// no logo here, so its name is set as words. Run from the repository's top:
//
//   PW=<a node_modules folder>/playwright node email/2026-12-iroh/draw.cjs
//
const fs = require('fs');
const path = require('path');
const { chromium } = require(process.env.PW || 'playwright');
const ROOT = path.resolve(__dirname, '../..');
const f = (p) => `file://${ROOT}/${p}`;

const kit = ['packages/uplink_icons/lib/lucide.g.dart', 'packages/uplink_icons/lib/lucide_more.dart']
  .filter((p) => fs.existsSync(`${ROOT}/${p}`)).map((p) => fs.readFileSync(`${ROOT}/${p}`, 'utf8')).join('\n');
const ic = (name) => {
  const m = kit.match(new RegExp(`LucideIcon\\.phosphor\\('${name}',\\s*'([^']*)',\\s*'([^']*)'\\)`));
  if (!m) throw new Error('no icon ' + name);
  return `<svg viewBox="0 0 256 256" fill="currentColor"><path d="${m[1]}" opacity=".22"/><path d="${m[2]}"/></svg>`;
};

// How the Direct route uses iroh (the book's chapter 34).
const PILLS = [
  ['wifi', 'QUIC'],
  ['key-round', 'Dialled by public key'],
  ['route', 'Hole punching'],
  ['eye-off', 'No DNS, no DHT'],
  ['network', 'Our own link helpers'],
  ['shield-check', 'Every stream proved'],
];

const html = `<!doctype html><meta charset="utf-8">
<link href="https://fonts.googleapis.com/css2?family=Saira:ital,wght@1,700;1,800;1,900&display=swap" rel="stylesheet">
<style>
  @font-face { font-family: Inter; src: url(${f('site/fonts/InterVariable-latin.ttf')}); font-weight: 100 900; }
  * { box-sizing: border-box; margin: 0; }
  body { width: 1600px; height: 900px; overflow: hidden; background: #040406; color: #fff; font-family: Inter, system-ui, sans-serif; -webkit-font-smoothing: antialiased; }
  #card { position: relative; width: 1600px; height: 900px; overflow: hidden; background-color: #040406;
    background-image:
      radial-gradient(1.6px 1.6px at 23px 41px, #fff 45%, transparent 55%),
      radial-gradient(1.2px 1.2px at 140px 120px, rgba(255,255,255,.8) 45%, transparent 55%),
      radial-gradient(1.4px 1.4px at 230px 60px, rgba(255,255,255,.6) 45%, transparent 55%),
      radial-gradient(1.2px 1.2px at 80px 250px, rgba(255,255,255,.5) 45%, transparent 55%),
      radial-gradient(1.8px 1.8px at 301px 203px, #fff 45%, transparent 55%),
      radial-gradient(1.2px 1.2px at 190px 290px, rgba(255,255,255,.45) 45%, transparent 55%),
      radial-gradient(1.2px 1.2px at 265px 140px, rgba(255,255,255,.6) 45%, transparent 55%);
    background-size: 320px 320px; }
  #card::before { content: ""; position: absolute; inset: 0;
    background: radial-gradient(48% 60% at 88% 18%, rgba(110,84,255,.30), transparent 70%), radial-gradient(60% 50% at 10% 100%, rgba(110,84,255,.14), transparent 70%); }
  /* A planet's edge rising at the right, lit along its rim. */
  #card::after { content: ""; position: absolute; width: 1500px; height: 1500px; border-radius: 50%; left: 980px; top: 520px;
    background: radial-gradient(closest-side, #07060d 96%, transparent 100%);
    box-shadow: 0 0 0 1.5px rgba(170,150,255,.55), 0 -10px 60px rgba(110,84,255,.45), inset 0 18px 50px rgba(110,84,255,.28); }
  #card > * { position: absolute; z-index: 2; }

  .brand { left: 84px; top: 70px; display: flex; align-items: center; gap: 28px; }
  .brand img { height: 74px; display: block; }
  .brand .bar { width: 2px; height: 56px; background: rgba(255,255,255,.28); }
  .brand .dv { display: flex; flex-direction: column; gap: 8px; }
  .brand .dv .word { font-family: Saira; font-style: italic; font-weight: 900; font-size: 52px; line-height: .9; letter-spacing: -.01em; }
  .brand .dv .plate img { height: 48px; display: block; }
  .brand .dv span { display: flex; align-items: center; gap: 10px; font-size: 15px; font-weight: 600; letter-spacing: .16em; text-transform: uppercase; color: rgba(255,255,255,.6); }
  .brand .dv svg { height: 20px; width: auto; display: block; }

  .eyebrow { left: 86px; top: 232px; display: inline-flex; align-items: center; gap: 12px; padding: 10px 18px 10px 14px; border-radius: 999px;
    background: rgba(110,84,255,.22); box-shadow: inset 0 0 0 1.5px rgba(160,140,255,.6); font-size: 19px; font-weight: 600; letter-spacing: .04em; }
  .eyebrow i { width: 10px; height: 10px; border-radius: 50%; background: #9d8bff; box-shadow: 0 0 12px 3px rgba(157,139,255,.8); }

  h1 { left: 80px; top: 300px; font-family: Saira; font-style: italic; font-weight: 900; font-size: 104px; line-height: .98; letter-spacing: -.01em; }
  h1 span { background: linear-gradient(90deg, #d9d0ff, #8f7bff); -webkit-background-clip: text; color: transparent; padding-right: .08em; }
  .sub { left: 84px; top: 528px; width: 760px; font-size: 25px; line-height: 1.45; color: rgba(255,255,255,.8); }

  .pills { left: 84px; top: 650px; width: 820px; display: flex; flex-wrap: wrap; gap: 12px; }
  .pill { display: inline-flex; align-items: center; gap: 10px; padding: 11px 18px 11px 13px; border-radius: 999px; font-size: 18.5px; font-weight: 600;
    background: rgba(255,255,255,.08); box-shadow: inset 0 0 0 1.5px rgba(255,255,255,.16); backdrop-filter: blur(6px); }
  .pill svg { width: 24px; height: 24px; color: #c8bcff; }

  .go { right: 72px; bottom: 64px; display: inline-flex; align-items: center; gap: 14px; padding: 18px 26px; border-radius: 18px;
    background: rgba(8,8,14,.72); box-shadow: inset 0 0 0 1.5px rgba(255,255,255,.2), 0 20px 60px rgba(0,0,0,.5); backdrop-filter: blur(10px); font-size: 24px; font-weight: 600; }
  .go small { display: block; font-size: 14px; font-weight: 600; letter-spacing: .16em; text-transform: uppercase; color: rgba(255,255,255,.55); margin-bottom: 4px; }
  .go .arrow { width: 44px; height: 44px; border-radius: 12px; display: grid; place-items: center; background: #6E54FF; font-size: 24px; }
</style>
<div id="card">
  <div class="brand"><img src="${f('site/art/uplink-logo.webp')}" alt=""><span class="bar"></span><span class="dv"><b class="word">iroh</b><span style="text-transform:none;letter-spacing:.06em">by n0.computer</span></span></div>
  <span class="eyebrow"><i></i>How Uplink uses iroh</span>
  <h1>Device to device.<br><span>No one between.</span></h1>
  <p class="sub">Uplink's Direct route runs on iroh: messages go straight to your friend's device, and no one is told where you are.</p>
  <div class="pills">${PILLS.map(([i, t]) => `<span class="pill">${ic(i)}${t}</span>`).join('')}</div>
  <div class="go"><span><small>How it works</small>uplinkmessenger.com/docs/under_the_hood</span><span class="arrow">→</span></div>
</div>`;

(async () => {
  const browser = await chromium.launch(process.env.PW_CHANNEL ? { channel: process.env.PW_CHANNEL } : {});
  const page = await browser.newPage({ viewport: { width: 1600, height: 900 }, deviceScaleFactor: 1.5 });
  const tmp = path.join(__dirname, '.draw.html');
  fs.writeFileSync(tmp, html);
  await page.goto('file://' + tmp);
  await page.evaluate(() => document.fonts.ready);
  await page.waitForTimeout(400);
  await page.locator('#card').screenshot({ path: path.join(__dirname, 'iroh-x.png') });
  fs.unlinkSync(tmp);
  await browser.close();
})();
