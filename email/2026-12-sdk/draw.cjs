// Draws the picture for the post calling developers to the SDK (sdk-x.png, 1600×900, X's 16:9; Matt, 2026-12-12: "make a
// post about the phone and voice calling on the website ready to try without an account ... make it about our SDK").
// The phone is the home page's own (phone.mjs); the code is the docs' (docs/sdk/web/), shortened. The SDK has no calls
// yet, so the calls are said to be on our site, and coming to it. Icons are the app's own kit. From the repository's top:
//
//   PW=<a node_modules folder>/playwright node email/2026-12-sdk/draw.cjs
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
const FACTS = [
  ['code', 'TypeScript, Rust, Go, Dart', 'or one tag on any page'],
  ['lock', 'Sealed end to end', 'the relay can’t read a word'],
  ['git-branch', 'MIT licensed', 'built in the open'],
];
const html = `<!doctype html><meta charset="utf-8">
<link href="https://fonts.googleapis.com/css2?family=Saira:ital,wght@1,800;1,900&family=JetBrains+Mono:wght@500;700&display=swap" rel="stylesheet">
<style>
  @font-face { font-family: Inter; src: url(${f('site/fonts/InterVariable-latin.ttf')}); font-weight: 100 900; }
  * { box-sizing: border-box; margin: 0; }
  body { width: 1600px; height: 900px; background: #050604; color: #fff; font-family: Inter, system-ui, sans-serif; -webkit-font-smoothing: antialiased; }
  #card { --a: #d2ff4d; position: relative; width: 1600px; height: 900px; overflow: hidden; background:
      radial-gradient(760px 640px at 1240px 430px, rgba(190,255,60,.20), transparent 72%),
      radial-gradient(900px 500px at 0% 110%, rgba(120,180,40,.12), transparent 70%),
      radial-gradient(1.2px 1.2px at 22px 22px, rgba(255,255,255,.13) 45%, transparent 55%) 0 0 / 44px 44px, #050604; }
  #card > * { position: absolute; }
  .brand { left: 84px; top: 66px; display: flex; align-items: center; gap: 26px; }
  .brand img { height: 74px; }
  .brand i { width: 2px; height: 54px; background: rgba(255,255,255,.28); }
  .brand b { font-size: 25px; font-weight: 700; display: block; }
  .brand small { display: block; margin-top: 4px; font-size: 17px; color: rgba(255,255,255,.62); }
  h1 { left: 80px; top: 196px; font-family: Saira; font-style: italic; font-weight: 900; font-size: 92px; line-height: .98; letter-spacing: -.012em; }
  h1 span { color: var(--a); }
  .sub { left: 84px; top: 402px; width: 740px; font-size: 25px; line-height: 1.42; color: rgba(255,255,255,.82); }
  .sub b { color: #fff; font-weight: 650; }
  .code { left: 84px; top: 530px; width: 832px; border-radius: 18px; background: #0d100a; box-shadow: 0 0 0 1.5px rgba(210,255,77,.34), 0 30px 70px rgba(0,0,0,.65); z-index: 3; overflow: hidden; }
  .code header { display: flex; align-items: center; gap: 9px; padding: 14px 20px; font-size: 16px; font-weight: 600; color: rgba(255,255,255,.6); border-bottom: 1px solid rgba(255,255,255,.08); }
  .code header u { width: 12px; height: 12px; border-radius: 50%; background: rgba(255,255,255,.2); }
  .code header span { margin-left: 8px; }
  .code pre { font: 500 20.5px/1.7 'JetBrains Mono', monospace; font-variant-ligatures: none; padding: 18px 24px 20px; color: #e9eee0; }
  .code .t { color: var(--a); font-weight: 700; } .code .k { color: #a7c7ff; } .code .s { color: #ffc98a; } .code .p { color: rgba(255,255,255,.45); }
  .phone { left: 878px; top: 22px; width: 690px; z-index: 2; filter: drop-shadow(0 40px 60px rgba(0,0,0,.7)); }
  .pin { z-index: 4; display: flex; align-items: center; gap: 14px; padding: 13px 22px 13px 15px; border-radius: 16px; background: #11150c; box-shadow: 0 0 0 1.5px rgba(255,255,255,.2), 0 18px 44px rgba(0,0,0,.7); }
  .pin .i { width: 44px; height: 44px; border-radius: 12px; display: grid; place-items: center; background: var(--a); color: #11150c; }
  .pin svg { width: 27px; height: 27px; } .pin b { display: block; font-size: 20px; } .pin small { display: block; margin-top: 2px; font-size: 16px; color: rgba(255,255,255,.68); }
  .calls { left: 1180px; top: 676px; }
  .foot { left: 84px; right: 84px; bottom: 44px; padding-top: 26px; border-top: 1.5px solid rgba(255,255,255,.13); display: flex; align-items: center; gap: 46px; z-index: 5; }
  .fact { display: flex; align-items: center; gap: 13px; } .fact svg { width: 34px; height: 34px; color: var(--a); }
  .fact b { display: block; font-size: 19px; } .fact small { display: block; margin-top: 2px; font-size: 16px; color: rgba(255,255,255,.62); }
  .url { margin-left: auto; font-size: 22px; font-weight: 700; }
</style>
<div id="card">
  <div class="brand"><img src="${f('site/art/uplink-logo.webp')}"><i></i><span><b>Uplink SDK</b><small>Developers wanted</small></span></div>
  <h1>Try it on our site.<br><span>Ship it on yours.</span></h1>
  <p class="sub">The live chat on our home page runs on the Uplink SDK. Put the same sealed chat on your site or in your game.<br><b>No accounts. No server of your own.</b></p>
  <div class="code"><header><u></u><u></u><u></u><span>your-site.html</span></header><pre><span class="p">&lt;</span><span class="t">script</span> <span class="k">src</span>=<span class="s">"https://satellite.im/sdk/uplink-chat.js"</span><span class="p">&gt;&lt;/</span><span class="t">script</span><span class="p">&gt;</span>
<span class="p">&lt;</span><span class="t">uplink-chat</span> <span class="k">space</span>=<span class="s">"your space’s link"</span><span class="p">&gt;&lt;/</span><span class="t">uplink-chat</span><span class="p">&gt;</span></pre></div>
  <img class="phone" src="${f('email/2026-12-sdk/phone.png')}">
  <div class="pin calls"><span class="i">${ic('phone')}</span><span><b>Voice calls, in the browser</b><small>Try one on our site. Coming to the SDK.</small></span></div>
  <div class="foot">${FACTS.map(([i, n, t]) => `<div class="fact">${ic(i)}<span><b>${n}</b><small>${t}</small></span></div>`).join('')}<span class="url">uplinkmessenger.com/docs/sdk</span></div>
</div>`;
(async () => {
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1600, height: 900 }, deviceScaleFactor: 1.5 });
  const tmp = path.join(__dirname, '.draw.html');
  fs.writeFileSync(tmp, html);
  await page.goto('file://' + tmp);
  await page.evaluate(() => document.fonts.ready);
  await page.waitForTimeout(400);
  await page.locator('#card').screenshot({ path: path.join(__dirname, 'sdk-x.png') });
  fs.unlinkSync(tmp);
  await browser.close();
})();
