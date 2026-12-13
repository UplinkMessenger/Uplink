// Draws the pictures for replies to "post what you're building" (Matt, 2026-12-12: "Make some posts in our style to drop in
// those "post what you're building" tweets", then "Build me images to post in our normal email style"). 1600×900, X's 16:9,
// at 1.5. The look is the other posts' (email/2026-12-sdk): near black, one accent, Saira, real screens, the app's own icon
// kit. window.png is the app's own paint (from email/2026-12-break-uplink), call.png the site's card (call.cjs). What the
// jokes rest on is in email/2026-12-digs/facts.md. From the repository's top; ONLY=1,4 draws some:
//
//   PW=<a node_modules folder>/playwright node email/2026-12-building/draw.cjs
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
const pin = (icon, b, small, style) => `<div class="pin" style="${style}"><span class="i">${ic(icon)}</span><span><b>${b}</b><small>${small}</small></span></div>`;
const win = `<img class="win" src="${f('email/2026-12-building/window.png')}">`;
const rows = (list) => `<div class="panel rows">${list.map(([i, a, b, on]) => `<div class="row ${on ? 'on' : ''}">${ic(i)}<span>${a}</span><b>${b}</b></div>`).join('')}</div>`;
// The sealed half is made here, the same every time.
let seed = 7; const rnd = () => (seed = (seed * 48271) % 2147483647) / 2147483647;
const hex = (n) => Array.from({ length: n }, () => Array.from({ length: 4 }, () => '0123456789abcdef'[Math.floor(rnd() * 16)]).join('')).join(' ');
const SEALED = ['lock', 'Sealed end to end', 'our relay can’t read a word'], FREE = ['wallet', 'No paid plan', 'nothing to subscribe to'];
const OPEN = ['git-branch', 'Open source', 'MIT licensed'], ALL = ['laptop', 'On everything you use', 'Mac, Windows, Linux, Android'];
const NONE = ['user-x', 'No account', 'no email, no phone number'];

// [file, accent, headline's lines (the last in the accent), what's under it, what's on the right, facts]
const SHOTS = [
  ['boosts', '255,201,51', ['Nobody has', 'to boost', 'this server.'], 'Uplink is group chat and voice for your people.<br><b>The banner is just a picture. You pick one.</b>', win + pin('image', 'This banner took 0 boosts', 'Somebody uploaded a PNG.', 'left:800px;top:222px'), [FREE, SEALED, ALL]],
  ['pricing', '176,140,255', ['Three plans.', 'All $0.', 'All the same.'], 'Uplink is group chat, voice and screen sharing.<br><b>There’s nothing to upgrade to.</b>', `<div class="plans">${[['Free', 'The whole app'], ['Pro', 'Also the whole app'], ['Ultra', 'Same, but you feel special']].map(([a, b]) => `<div class="panel plan"><h3>${a}</h3><strong>$0</strong><p>${b}</p></div>`).join('')}</div>`, [SEALED, OPEN, ALL]],
  ['sealed', '255,122,61', ['Group chat', 'that we', 'can’t read.'], 'Not “we promise we won’t.” Can’t.<br><b>Chats are sealed on your device before they leave it.</b>', `${win}<div class="cut"><div class="hex">${Array.from({ length: 34 }, () => `<p style="opacity:${(.45 + rnd() * .55).toFixed(2)}">${hex(24)}</p>`).join('')}</div></div><span class="tag" style="left:800px;top:88px">Your group sees this</span><span class="tag hot" style="left:1290px;top:634px">We see this</span>`, [SEALED, NONE, OPEN]],
  ['call', '74,222,128', ['Call a friend', 'from our', 'home page.'], 'Start a call, send them the code, talk.<br><b>No sign-up. No download. Not even a name.</b>', `<img class="card" src="${f('email/2026-12-building/call.png')}">`, [['lock', 'Sealed end to end', 'between the people in it'], NONE, ['headphones', 'Up to six people', 'right in the browser']]],
  ['nothing', '86,190,255', ['We know so little', 'about you it’s', 'kind of rude.'], 'Uplink is private group chat and voice.<br><b>Open it, pick a name, start talking.</b>', rows([['mail', 'Your email', 'never asked'], ['phone', 'Your phone number', 'not needed'], ['image', 'Your ID', 'keep it'], ['eye-off', 'Your face', 'no thanks'], ['lock', 'Your messages', 'can’t read them', 1]]), [SEALED, FREE, OPEN]],
  ['included', '64,224,208', ['HD isn’t a perk.', 'It’s just on.'], 'Uplink is group chat and voice for your people.<br><b>The good stuff is the only version we made.</b>', rows([['monitor', 'Video', 'up to 4K'], ['volume-2', 'Call sound', 'up to 510 kb/s'], ['file', 'Files', 'up to 2 GB'], ['palette', 'Your own colors', 'all of them'], ['wallet', 'Per month', '$0', 1]]), [FREE, SEALED, ALL]],
  ['kyle', '255,122,217', ['Every server', 'has a Kyle.', 'Free him.'], 'Kyle pays so the rest of you get a banner.<br><b>On Uplink, everyone gets one. Kyle gets lunch.</b>', `<div class="panel feed">${'<p><i>→</i><b>Kyle</b> just boosted the server!</p>'.repeat(5)}<div class="say"><b>Kyle</b><span>ok where’s my banner</span></div></div>`, [FREE, SEALED, ALL]],
  ['building', '210,255,77', ['Group chat', 'and voice that’s', 'actually private.'], '<b>That’s what we’re building.</b><br>Free, open source, and nobody asks for your ID.', win + pin('headphones', 'The Lounge · 4 talking', 'Nobody else can hear them.', 'left:800px;top:572px'), [SEALED, NONE, OPEN]],
];
const css = `
  @font-face { font-family: Inter; src: url(${f('site/fonts/InterVariable-latin.ttf')}); font-weight: 100 900; }
  * { box-sizing: border-box; margin: 0; }
  body { width: 1600px; background: #050506; color: #fff; font-family: Inter, system-ui, sans-serif; -webkit-font-smoothing: antialiased; }
  .shot { --a: rgb(var(--ac)); position: relative; width: 1600px; height: 900px; overflow: hidden; background:
      radial-gradient(820px 660px at 1230px 400px, rgba(var(--ac),.24), transparent 72%),
      radial-gradient(900px 500px at 0% 112%, rgba(var(--ac),.11), transparent 70%),
      radial-gradient(1.2px 1.2px at 22px 22px, rgba(255,255,255,.13) 45%, transparent 55%) 0 0 / 44px 44px, #050506; }
  .shot > * { position: absolute; }
  .brand { left: 84px; top: 66px; display: flex; align-items: center; gap: 26px; } .brand img { height: 74px; } .brand i { width: 2px; height: 54px; background: rgba(255,255,255,.28); }
  .brand b { font-size: 25px; font-weight: 700; display: block; } .brand small { display: block; margin-top: 4px; font-size: 17px; color: rgba(255,255,255,.62); }
  .copy { left: 84px; top: 186px; width: 720px; height: 548px; display: flex; flex-direction: column; justify-content: center; z-index: 4; }
  h1 { font: italic 900 92px/.99 Saira; letter-spacing: -.012em; white-space: nowrap; margin-left: -4px; } h1 span { display: block; } h1 span:last-child { color: var(--a); }
  .sub { margin-top: 34px; font-size: 27px; line-height: 1.45; color: rgba(255,255,255,.8); } .sub b { color: #fff; font-weight: 650; }
  .win, .cut { left: 850px; top: 108px; width: 820px; height: 615px; transform: perspective(2200px) rotateY(-9deg) rotateX(2deg); transform-origin: 0 50%; }
  .win { border-radius: 16px; box-shadow: 0 0 0 1.5px rgba(255,255,255,.16), 0 40px 90px rgba(0,0,0,.75); }
  .cut { border-radius: 16px; overflow: hidden; clip-path: polygon(62% 0, 100% 0, 100% 100%, 46% 100%); background: #190b04; } .hex { padding: 12px; font: 700 15px/18px 'JetBrains Mono', monospace; color: var(--a); white-space: nowrap; }
  .tag { z-index: 4; padding: 13px 24px; border-radius: 40px; background: #fff; color: #0b0b0b; font-size: 22px; font-weight: 750; box-shadow: 0 14px 34px rgba(0,0,0,.6); } .tag.hot { background: var(--a); }
  .pin { z-index: 4; display: flex; align-items: center; gap: 18px; padding: 17px 30px 17px 19px; border-radius: 20px; background: #101013; box-shadow: 0 0 0 1.5px rgba(var(--ac),.6), 0 22px 54px rgba(0,0,0,.8); }
  .pin .i { width: 60px; height: 60px; border-radius: 16px; display: grid; place-items: center; background: var(--a); color: #101013; } .pin svg { width: 37px; height: 37px; } .pin b { display: block; font-size: 27px; letter-spacing: -.01em; } .pin small { display: block; margin-top: 3px; font-size: 20px; color: rgba(255,255,255,.7); }
  .panel { background: #0e0e11; border-radius: 24px; box-shadow: 0 0 0 1.5px rgba(var(--ac),.34), 0 34px 80px rgba(0,0,0,.65); }
  .rows { left: 876px; top: 176px; width: 640px; padding: 14px; } .row { display: flex; align-items: center; gap: 22px; height: 102px; padding: 0 26px; font-size: 29px; font-weight: 650; letter-spacing: -.01em; border-bottom: 1.5px solid rgba(255,255,255,.07); } .row svg { width: 42px; height: 42px; color: var(--a); } .row b { margin-left: auto; font-weight: 600; color: rgba(255,255,255,.66); }
  .row.on { border: 0; border-radius: 15px; margin-top: 8px; background: var(--a); color: #0b0b0b; font-weight: 800; } .row.on svg, .row.on b { color: #0b0b0b; } .row.on b { font-weight: 850; }
  .plans { left: 850px; top: 230px; width: 666px; display: flex; flex-direction: column; gap: 20px; } .plan { display: grid; grid-template-columns: 1fr auto; align-items: center; height: 138px; padding: 0 36px; } .plan h3 { font: italic 900 40px/1 Saira; color: var(--a); align-self: end; } .plan p { font-size: 24px; color: rgba(255,255,255,.74); align-self: start; margin-top: 9px; } .plan strong { grid-row: 1 / 3; grid-column: 2; font: italic 900 84px/1 Saira; }
  .card { left: 850px; top: 200px; width: 666px; box-shadow: 0 40px 90px rgba(0,0,0,.7); border-radius: 12px; }
  .feed { left: 850px; top: 176px; width: 666px; padding: 34px 40px 38px; } .feed p { font-size: 29px; padding: 12px 0; color: rgba(255,255,255,.7); } .feed p i { font-style: normal; font-weight: 900; color: var(--a); margin-right: 18px; } .feed p b { color: var(--a); } .say { margin-top: 20px; padding-top: 26px; border-top: 1.5px solid rgba(255,255,255,.1); } .say b { display: block; font-size: 25px; color: #5cc8ff; } .say span { display: block; margin-top: 6px; font-size: 48px; font-weight: 750; letter-spacing: -.03em; }
  .foot { left: 84px; right: 84px; bottom: 44px; padding-top: 26px; border-top: 1.5px solid rgba(255,255,255,.13); display: flex; align-items: center; gap: 46px; z-index: 5; }
  .fact { display: flex; align-items: center; gap: 13px; } .fact svg { width: 36px; height: 36px; color: var(--a); } .fact b { display: block; font-size: 20px; } .fact small { display: block; margin-top: 2px; font-size: 16.5px; color: rgba(255,255,255,.64); } .url { margin-left: auto; font-size: 25px; font-weight: 750; }`;
const only = (process.env.ONLY || '').split(',').filter(Boolean).map(Number);
if (require.main === module) (async () => {
  const tmp = path.join(__dirname, '.draw.html');
  fs.writeFileSync(tmp, `<!doctype html><meta charset="utf-8"><link href="https://fonts.googleapis.com/css2?family=Saira:ital,wght@1,900&family=JetBrains+Mono:wght@700&display=swap" rel="stylesheet"><style>${css}</style>` +
    SHOTS.map(([, ac, h, sub, right, facts]) => `<div class="shot" style="--ac:${ac}"><div class="brand"><img src="${f('site/art/uplink-logo.webp')}"><i></i><span><b>Uplink</b><small>Private group chat and voice</small></span></div>
      <div class="copy"><h1>${h.map((l) => `<span>${l}</span>`).join('')}</h1><p class="sub">${sub}</p></div>${right}
      <div class="foot">${facts.map(([i, n, t]) => `<div class="fact">${ic(i)}<span><b>${n}</b><small>${t}</small></span></div>`).join('')}<span class="url">uplinkmessenger.com</span></div></div>`).join(''));
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1600, height: 900 }, deviceScaleFactor: 1.5 });
  await page.goto('file://' + tmp);
  // A headline is as large as it can be in its column.
  await page.evaluate(async () => { await document.fonts.ready; for (const h of document.querySelectorAll('h1')) { let s = 104; do h.style.fontSize = `${s--}px`; while (Math.max(...[...h.children].map((l) => { const r = document.createRange(); r.selectNodeContents(l); return r.getBoundingClientRect().width; })) > 700); } });
  await page.waitForTimeout(400);
  for (const [i, [name]] of SHOTS.entries()) if (!only.length || only.includes(i + 1)) await page.locator('.shot').nth(i).screenshot({ path: path.join(__dirname, `${i + 1}-${name}.png`) });
  fs.unlinkSync(tmp);
  await browser.close();
})();
module.exports = { css, ic, pin, win, f, hex, rnd, chromium };
