// Five X posts for "Pay to DM me" (Matt, 2026-12-12: "since we will have the ability to have pay me to dm me features work
// up 5 diffferent twitter post images for this feature"). The look is the other posts' (email/2026-12-building,
// email/2026-12-features): 1600×900 at 1.5, near black, one accent, Saira, the app's own icon kit. What each claim rests
// on is the feature as built (docs/tips_and_pay_to_dm.md §5 on branch claude/gmfb-161-tips-paydm-3a19b0):
//
// - a price from 5 to 1,000 Stardust, set in Settings › Privacy › Pay to DM me;
// - a stranger (anyone not already a friend) pays it to send a request; the relay holds it;
// - accepted or declined: all of it back; unanswered 7 days: all of it back; blocked: kept, less Uplink's 5%;
// - a paid request sits at the top of Messages under "Paid to reach you", with Block and Accept;
// - a paid request carries no first message yet, so none is drawn; not on iPhone, so nothing says "everywhere".
//
//   PW=<a node_modules folder>/playwright node email/2026-12-pay-to-dm/draw.cjs        ONLY=1,3 draws some
//
const fs = require('fs'), path = require('path');
const { css, ic, f, chromium } = require('../2026-12-building/draw.cjs');
const X = (inner) => `<div class="right">${inner}</div>`;
const R = (...l) => X(`<div class="panel rw">${l.map(([i, a, b], k) => `<div class="row ${k === l.length - 1 ? 'on' : ''}">${ic(i)}<span>${a}</span><b>${b}</b></div>`).join('')}</div>`);
const D = (title, text, ...btns) => X(`<div class="panel dl"><h3>${title}</h3><p>${text}</p><div>${btns.map((b, i) => `<span class="${i === btns.length - 1 ? 'on' : ''}">${b}</span>`).join('')}</div></div>`);
const S = (n, label) => X(`<div class="st"><strong>${n}</strong><span>${label}</span></div>`);
/** The top of Messages: paid requests, the first one open. */
const PAID = (...who) => X(`<div class="panel pd"><header>${ic('circle-dollar-sign')}<b>Paid to reach you</b><span>${who.length} waiting</span></header>${who.map(([n, at, p], i) => `<div class="rq ${i ? '' : 'top'}"><u>${n[0]}</u><span><b>${n}</b><small>${at}</small></span><em>✦ ${p}</em></div>${i ? '' : `<div class="bt"><span>${ic('ban')}Block</span><span class="on">${ic('check')}Accept</span></div>`}`).join('')}</div>`);

const PRICE = ['circle-dollar-sign', 'You set the price', '5 to 1,000 Stardust'], BACK = ['undo-2', 'Back when you accept', 'or after 7 days'];
const KEEP = ['ban', 'Block it, keep it', '95% of it is yours'], FRIENDS = ['users', 'Friends never pay', 'only people new to you'];

// [file, who it's for, accent, headline (| between lines, * for the accent), the line under it, right, facts]
const G = '255,201,51', P = '176,140,255', L = '210,255,77', PK = '255,122,217', TL = '64,224,208';
const ALL = [
  ['inbox', 'For creators', G, 'Your DMs,|*by appointment.', 'Strangers pay your price to reach you. Accept them and they get it all back.', PAID(['Maya Ortiz', '@maya · just now', 50], ['Theo Brandt', '@theo · 2 h ago', 50], ['Jo Park', '@jopark · yesterday', 50]), [PRICE, BACK, KEEP]],
  ['spam', 'Pay to DM me', P, 'Spam is free.|*Not here.', 'Put a price on reaching you. Bots don’t pay ✦50 to say hi.', S('✦ 50', 'what someone new pays to send you a request'), [PRICE, FRIENDS, BACK]],
  ['fair', 'Fair both ways', L, 'Answer them and|they get|*every bit back.', 'You only keep it when you block them. Leave it a week and it goes home on its own.', R(['check', 'You accept', 'back to them'], ['x', 'You decline', 'back to them'], ['hourglass', 'No answer in 7 days', 'back to them'], ['ban', 'You block them', 'yours, less 5%']), [BACK, KEEP, FRIENDS]],
  ['price', 'You set the price', PK, 'Friends are free.|*Everyone else|*pays to ask.', 'Pick a price from 5 to 1,000 Stardust in Settings › Privacy. Turn it off any time.', R(['shield', 'Pay to DM me', 'on'], ['circle-dollar-sign', 'Your price', '✦ 50'], ['users', 'Your friends', 'never pay'], ['user-plus', 'Everyone else', 'pays to ask']), [PRICE, FRIENDS, KEEP]],
  ['reach', 'For reaching out', TL, 'Want their|attention?|*Mean it.', 'Pay what they ask to send a request. When they accept, it comes straight back.', D('Add @dana', 'Dana asks ✦50 to hear from someone new. You get all of it back when she accepts.', 'Cancel', 'Pay ✦50'), [BACK, PRICE, FRIENDS]],
];
const more = `
  .right { left: 850px; top: 60px; width: 666px; height: 690px; display: flex; flex-direction: column; justify-content: center; z-index: 2; }
  .sub, .dl p, .st span { text-wrap: balance; }
  .rw { padding: 14px; } .rw .row span, .rw .row b { white-space: nowrap; }
  .dl { padding: 50px 48px 46px; } .dl h3 { font-size: 46px; line-height: 1.12; letter-spacing: -.03em; } .dl p { margin: 20px 0 40px; font-size: 30px; line-height: 1.4; color: rgba(255,255,255,.74); } .dl div { display: flex; gap: 16px; } .dl div span { flex: 1; text-align: center; padding: 20px 10px; border-radius: 16px; background: #26262b; font-size: 27px; font-weight: 700; } .dl div span.on { background: var(--a); color: #0b0b0b; font-weight: 800; }
  .st { text-align: center; } .st strong { display: block; font: italic 900 300px/1 Saira; color: var(--a); text-shadow: 0 0 90px rgba(var(--ac),.5); white-space: nowrap; } .st span { display: block; margin: 24px auto 0; max-width: 560px; font-size: 33px; font-weight: 600; line-height: 1.35; color: rgba(255,255,255,.86); }
  .pd { padding: 30px 30px 18px; } .pd header { display: flex; align-items: center; gap: 16px; padding: 0 6px 22px; } .pd header svg { width: 42px; height: 42px; color: var(--a); } .pd header b { font-size: 33px; letter-spacing: -.02em; } .pd header span { margin-left: auto; font-size: 23px; font-weight: 650; color: var(--a); }
  .rq { display: flex; align-items: center; gap: 20px; padding: 20px 12px; border-top: 1.5px solid rgba(255,255,255,.08); } .rq u { flex: none; display: grid; place-items: center; width: 70px; height: 70px; border-radius: 50%; background: #34343b; font-size: 30px; font-weight: 800; text-decoration: none; } .rq.top u { background: var(--a); color: #0b0b0b; }
  .rq b { display: block; font-size: 30px; letter-spacing: -.01em; } .rq small { display: block; margin-top: 3px; font-size: 22px; color: rgba(255,255,255,.6); } .rq em { margin-left: auto; font-style: normal; font: italic 900 40px/1 Saira; color: var(--a); }
  .bt { display: flex; gap: 14px; padding: 4px 12px 22px; } .bt span { flex: 1; display: flex; align-items: center; justify-content: center; gap: 12px; padding: 17px 0; border-radius: 15px; background: #26262b; font-size: 26px; font-weight: 750; } .bt svg { width: 30px; height: 30px; } .bt span.on { background: var(--a); color: #0b0b0b; }
  .for { align-self: flex-start; margin-bottom: 30px; padding: 11px 24px 12px; border-radius: 40px; background: rgba(var(--ac),.16); color: var(--a); font-size: 24px; font-weight: 750; }
  .copy { width: 730px; } h1 span:last-child { color: inherit; } h1 em { color: var(--a); font-style: inherit; }`;
const mark = (h) => h.split('|').map((l) => l[0] === '*' ? `<span><em>${l.slice(1)}</em></span>` : `<span>${l}</span>`).join('');
const only = new Set((process.env.ONLY || '').split(',').filter(Boolean).map(Number));
(async () => {
  const tmp = path.join(__dirname, '.draw.html');
  fs.writeFileSync(tmp, `<!doctype html><meta charset="utf-8"><link href="https://fonts.googleapis.com/css2?family=Saira:ital,wght@1,900&display=swap" rel="stylesheet"><style>${css}${more}</style>` +
    ALL.map(([, who, ac, h, sub, right, facts], i) => `<div class="shot" id="n${i + 1}" style="--ac:${ac}"><div class="brand"><img src="${f('site/art/uplink-logo.webp')}"><i></i><span><b>Uplink</b><small>Private group chat and voice</small></span></div>
      <div class="copy"><span class="for">${who}</span><h1>${mark(h)}</h1><p class="sub">${sub}</p></div>${right}
      <div class="foot">${facts.map(([a, n, t]) => `<div class="fact">${ic(a)}<span><b>${n}</b><small>${t}</small></span></div>`).join('')}<span class="url">uplinkmessenger.com</span></div></div>`).join(''));
  const browser = await chromium.launch(process.env.CHROME ? { executablePath: process.env.CHROME } : {});
  const page = await browser.newPage({ viewport: { width: 1600, height: 900 }, deviceScaleFactor: 1.5 });
  await page.goto('file://' + tmp);
  const bad = await page.evaluate(async () => {
    await document.fonts.ready;
    const wide = (e) => { const r = document.createRange(); r.selectNodeContents(e); return r.getBoundingClientRect().width; }, bad = [];
    for (const h of document.querySelectorAll('h1')) { let s = 104; do h.style.fontSize = `${s--}px`; while (Math.max(...[...h.children].map(wide)) > 690 || h.parentNode.scrollHeight > h.parentNode.clientHeight); if (s < 56) bad.push(`${h.closest('.shot').id} headline ${s}`); }
    for (const n of document.querySelectorAll('.st strong')) { let s = 300; while (wide(n) > 640) n.style.fontSize = `${s -= 4}px`; }
    for (const r of document.querySelectorAll('.row, .rq, .dl div span, .foot')) if (r.scrollWidth > r.clientWidth + 1) bad.push(`${r.closest('.shot').id} ${r.textContent}`);
    for (const r of document.querySelectorAll('.right')) if (r.firstElementChild.offsetHeight > 640) bad.push(`${r.closest('.shot').id} tall ${r.firstElementChild.offsetHeight}`);
    return bad;
  });
  console.log(ALL.length, 'in all; too big:', bad.join(' · ') || 'none');
  await page.waitForTimeout(500);
  for (const [i, [name]] of ALL.entries()) if (!only.size || only.has(i + 1)) await page.locator(`#n${i + 1}`).screenshot({ path: path.join(__dirname, `${i + 1}-${name}.png`) });
  fs.unlinkSync(tmp);
  await browser.close();
})();
