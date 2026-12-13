// Ninety picture-only posts for X in big bold type, each with Uplink's address (Matt, 2026-12-12: "make it big bold text
// ... take a dig", "leave discords name out but say enough that people will know what we're talking about", "draw 40
// images instead"). 1600×900, X's 16:9. What each leans on is in facts.md: nobody is named, and nobody is said to sell
// data. From the repository's top (ONLY=2,11 draws those alone):
//
//   PW=<a node_modules folder>/playwright node email/2026-12-digs/draw.cjs
//
const fs = require('fs'), path = require('path');
const { chromium } = require(process.env.PW || 'playwright');
const ROOT = path.resolve(__dirname, '../..'), f = (p) => `file://${ROOT}/${p}`;
const kit = ['lucide.g.dart', 'lucide_more.dart'].map((p) => fs.readFileSync(`${ROOT}/packages/uplink_icons/lib/${p}`, 'utf8')).join('\n');
const ic = (name, size, style = '') => {
  const m = kit.match(new RegExp(`LucideIcon\\.phosphor\\('${name}',\\s*'([^']*)',\\s*'([^']*)'\\)`));
  if (!m) throw new Error('no icon ' + name);
  return `<svg viewBox="0 0 256 256" width="${size}" height="${size}" style="display:block;${style}" fill="currentColor"><path d="${m[1]}" opacity=".2"/><path d="${m[2]}"/></svg>`;
};
let seed = 11; const rnd = () => ((seed = (seed * 16807) % 2147483647) / 2147483647);
const cipher = (n) => Array.from({ length: n }, () => 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz0123456789+/='[Math.floor(rnd() * 61)]).join('');

// Grounds: [ground, ink, accent].
const K = ['#08080b', '#fff', '#d2ff4d'], Y = ['#ffd91a', '#0b0b0b', '#e5172d'], R = ['#f0263c', '#fff', '#0b0b0b'], W = ['#f5f3ec', '#0b0b0b', '#2b3bff'],
  P = ['#4b1fe0', '#fff', '#ffe14a'], G = ['#12e07a', '#06140c', '#fff'], O = ['#ff5b1f', '#0b0b0b', '#fff'], B = ['#1735ff', '#fff', '#7dffcf'],
  H = ['#ff6fc0', '#1a0612', '#fff'], N = ['#06121f', '#fff', '#5cc8ff'];
// t: the line, *starred* words in the accent. box: where it goes [left, top, width, height]. x: anything drawn with it.
const at = (l, t, html, style = '') => `<div class="a" style="left:${l}px;top:${t}px;${style}">${html}</div>`;
const FULL = [80, 55, 1420, 685], LEFT = [80, 70, 900, 660];
const id = (inner, turn, l = 1010, t = 190) => at(l, t, `<div class="id"><header>IDENTITY CARD</header><div class="idf">${inner}</div><div class="idl"><i></i><i></i><i style="width:60%"></i><i style="width:80%"></i></div></div>`, `transform:rotate(${turn}deg)`);
const bubble = (text, me, size = 62) => `<div class="b ${me ? 'me' : ''}" style="font-size:${size}px">${text}</div>`;

const ALL = [
  ['never-asked', K, 'We can’t|leak your ID.|*We never|asked for it.*', FULL],
  ['70000', R, '70,000|*ID photos.*', [80, 60, 1440, 520], at(84, 596, 'One chat app. Not ours.', 'font-size:60px;font-weight:800;letter-spacing:-.02em') + at(84, 680, 'The number it said may have been exposed in 2025. We have zero, because we never ask.', 'font-size:29px;font-weight:600')],
  ['passport', Y, 'Your group chat|doesn’t need|*your passport.*', FULL],
  ['other-one', P, 'You know|the app.|*We’re the|other one.*', FULL],
  ['if-we-tried', B, 'We couldn’t read|your chats|*if we tried.*', FULL],
  ['what-we-see', W, '', FULL, at(84, 80, 'Your group chat, as we see it:', 'font-size:54px;font-weight:800;letter-spacing:-.02em') + at(84, 200, `<div class="red">lol <s>xxxxxxxx</s> did</div><div class="red"><s>xxxxx</s> see <s>xxxxxxx</s></div><div class="red"><s>xxxxxxxxxxxxxxx</s></div>`) + at(84, 690, '(We can’t even see the lol.)', 'font-size:40px;font-weight:700;color:#2b3bff')],
  ['face-scan', H, 'No face scan.|*Just chat.*', [80, 70, 1440, 660]],
  ['things-weve-read', Y, '', FULL, at(84, 66, 'Things we’ve read<br>in your chats:', 'font:italic 900 124px/.95 Saira') + at(90, 350, '<div class="ln">1.</div><div class="ln">2.</div><div class="ln">3.</div>', 'width:1400px')],
  ['leak-this', K, '*Leak this.*', [80, 180, 1440, 420], '', () => `<div class="ci">${cipher(2600)}</div>`],
  ['read-our-code', W, 'Read their|privacy policy.|*Then read our code.*', FULL],
  ['their-words', N, '“…collect and store|the messages|you send…”', [80, 50, 1440, 460], at(84, 540, 'A real line from another chat app’s privacy policy.', 'font-size:38px;font-weight:600;opacity:.75') + at(84, 608, 'Ours go through scrambled. We can’t read a word.', 'font-size:50px;font-weight:800;color:#5cc8ff;letter-spacing:-.02em')],
  ['not-you', H, 'It’s not you.|*It’s your|chat app.*', FULL],
  ['move-it', G, 'Move the|*group chat.*', FULL],
  ['lurker', K, 'Your group chat|has a lurker.|*It’s the app.*', FULL],
  ['nah', O, '“ID, please.”|*Nah.*', FULL],
  ['the-email', W, '', FULL, at(150, 80, `<div class="mail"><header><b>Your chat app</b><span>3:12 AM</span></header><h2>We’re sorry. It’s about the photo<br>of your ID.</h2><p>We take your privacy very seriously…</p></div>`, 'transform:rotate(-2deg)') + at(84, 560, 'An email we’ll never<br>have to send.', 'font:italic 900 92px/.95 Saira;color:#2b3bff')],
  ['product', Y, 'If it’s free,|you’re the product.|*Unless the|code’s public.*', FULL],
  ['in-peace', P, 'Talk shit|*in peace.*', FULL],
  ['cant-see', K, 'We can’t|*see shit.*', LEFT, at(1010, 150, ic('eye-off', 500), 'color:#d2ff4d;transform:rotate(-8deg)')],
  ['snitches', R, 'Snitches|get stitches.|*We get|gibberish.*', FULL],
  ['paperwork', B, 'All the|voice chat.|*None of the|paperwork.*', FULL],
  ['show-nothing', G, 'Keep it in|your wallet.', LEFT, id('<span style="font:900 150px/1 Saira">:)</span>', 8)],
  ['stays', N, 'What happens in|the group chat|*stays in|the group chat.*', FULL],
  ['selfie', O, 'Send selfies|to your friends.|*Not to|your chat app.*', FULL],
  ['gamertag', K, 'Gamertag:|yes.|*Government|name: no.*', FULL],
  ['sign-up', W, '', FULL, at(84, 76, 'Our whole sign-up form:', 'font:italic 900 104px/1 Saira') + at(84, 240, '<div class="fm off">Passport</div><div class="fm off">Selfie</div><div class="fm off">Phone number</div><div class="fm on">Pick a name</div>')],
  ['just-kidding', P, 'Trust us.|*Just kidding.*|Check the code.', FULL],
  ['license', Y, 'We don’t want your|*driver’s license.*|You look great|in it though.', FULL],
  ['the-talk', K, '', FULL, at(80, 70, bubble('we need to talk', 1) + bubble('is it the ID thing') + bubble('it’s the ID thing', 1) + bubble('ok where are we going'), 'width:1440px;display:flex;flex-direction:column;gap:22px')],
  ['poll', B, '', FULL, at(84, 76, 'Should a chat app<br>have your passport?', 'font:italic 900 124px/.95 Saira') + at(84, 370, '<div class="pl" style="--w:100%"><b>No</b></div><div class="pl" style="--w:100%"><b>Also no</b></div>', 'width:1432px')],
  ['your-mom', H, 'Your mom doesn’t|read your DMs.|*Neither do we.*', FULL],
  ['leave', N, '', FULL, at(250, 110, '<div class="dg"><h2>Leave the app that<br>wants your ID?</h2><p>Your friends can come too.</p><div><span>Leave</span><span class="go">Leave, but faster</span></div></div>')],
  ['cant-leak', G, 'Can’t leak|*what we|can’t read.*', FULL],
  ['search', W, '*We’ll wait.*', [80, 420, 1440, 310], at(84, 90, 'Go ahead, look it up:', 'font-size:58px;font-weight:800;letter-spacing:-.02em') + at(84, 210, `<div class="sr">${ic('search', 64)}<span>my chat app data breach</span><i></i></div>`)],
  ['actual-server', O, 'Your own server.|*Like, an|actual one.*', FULL],
  ['receipt', R, 'What we|charge *for|privacy.*', [80, 70, 800, 660], at(990, 50, '<div class="rc"><h3>UPLINK</h3><p><span>1 group chat</span><b>0.00</b></p><p><span>1 voice room</span><b>0.00</b></p><p><span>Your passport</span><b>NO</b></p><p><span>Your face</span><b>NO</b></p><p class="tt"><span>TOTAL</span><b>FREE</b></p><em>KEEP YOUR ID</em></div>', 'transform:rotate(4deg)')],
  ['who-can-read', P, 'Who can read it:|you, your friends.|*End of list.*', FULL],
  ['friends-dont', Y, 'Friends don’t|let friends upload|*their passport.*', FULL],
  ['memory', K, 'The only thing|we leak|*is memory.*', FULL],
  ['shitposting', B, 'Come for|the privacy.|*Stay for the|shitposting.*', FULL],
  // 41 to 50: "can we make some mogging on discord", "images 10 of them" (Matt, 2026-12-12).
  ['name-king', K, '', FULL, at(80, 130, '<div class="wh">them</div>' + bubble('please upload a photo of your ID', 0, 72) + '<div class="wh" style="align-self:flex-end;margin-top:34px">us</div>' + bubble('what’s your name king', 1, 104), 'width:1440px;display:flex;flex-direction:column;gap:16px')],
  ['privacy-mogged', R, 'Privacy mogged|*by an app|with 700 people.*', FULL],
  ['side-by-side', W, '', FULL, at(84, 60, `<table><tr><th></th><th>The other app</th><th class="us">Uplink</th></tr><tr><td>Calls sealed end to end</td><td>Yes</td><td class="us">Yes</td></tr><tr><td>Texts sealed end to end</td><td>No</td><td class="us">Yes</td></tr><tr><td>Might ask for your ID</td><td>Yes</td><td class="us">Never</td></tr><tr><td>Verdict</td><td>Mogged</td><td class="us">Mogging</td></tr></table>`)],
  ['server-mogged', P, 'They call it|a server.|*You can actually|run ours.*', FULL],
  ['emojis', Y, 'Paying monthly|for emojis.|*Still getting mogged.*', FULL],
  ['math', B, 'They have a whole|trust team.|*We have math.*', FULL],
  ['not-to-scale', G, '', FULL, at(84, 60, 'Privacy<br>(not to scale)', 'font:italic 900 112px/.95 Saira') + at(880, 690, '', 'width:250px;height:26px;background:#06140c') + at(880, 626, 'Them', 'width:250px;text-align:center;font-size:44px;font-weight:800') + at(1210, 120, 'Us', 'width:310px;height:596px;background:#06140c;color:#12e07a;text-align:center;font:italic 900 130px/1 Saira;padding-top:36px')],
  ['tier-list', N, '', FULL, at(84, 56, [['S', '#ff6b6b', 'Sealed texts. Sealed calls. No ID.'], ['A', '#ffb04d', 'Passing notes in class'], ['B', '#ffe14a', 'Yelling across the street'], ['F', '#9aa7b4', 'Uploading your passport to say “gg”']].map(([t, c, w]) => `<div class="ti"><b style="background:${c}">${t}</b><span>${w}</span></div>`).join(''), 'width:1432px')],
  ['gg', O, 'Bro uploaded|his passport|*to say “gg”.*', FULL],
  ['privacymaxxing', H, 'Stop looksmaxxing.|*Start|privacymaxxing.*', FULL],
  // 51 to 60: "some more shitposts ragging on [their] paid features being trash and ours being 100% free", "a bit cringe"
  // of the ten before (Matt, 2026-12-12): drier, and no slang.
  ['two-gigs', K, '1 GB files:|$9.99 a month.|*2 GB files:|free.*', [80, 45, 1420, 640], at(84, 708, 'Their top plan. Our only plan.', 'font-size:36px;font-weight:650;opacity:.7')],
  ['colors', Y, 'They charge for|app colors.|*Colors.*', FULL],
  ['hd', B, 'HD video|*is not a perk.|It’s 2026.*', FULL],
  ['statement', W, '', FULL, at(84, 60, [['Rent', '$1,450.00'], ['Electric', '$92.17'], ['Groceries', '$310.44'], ['Sharing your screen in HD', '$9.99']].map(([a, b], i) => `<div class="bk ${i === 3 ? 'hot' : ''}"><span>${a}</span><b>${b}</b></div>`).join(''), 'width:1432px') + at(84, 640, 'One of these is optional.', 'font:italic 900 88px/1 Saira')],
  ['pricing', P, '', FULL, at(84, 56, 'Our pricing:', 'font:italic 900 110px/1 Saira') + at(84, 210, [['Free', 'The whole app'], ['Pro', 'Also the whole app'], ['Ultra', 'Same, but you feel special']].map(([a, b]) => `<div class="pc"><h3>${a}</h3><strong>$0</strong><p>${b}</p></div>`).join(''), 'width:1432px;display:flex;gap:28px')],
  ['lunch', G, 'Cancel it.|*Buy lunch.*', FULL],
  ['popup', N, '', FULL, at(210, 90, '<div class="dg" style="width:1180px;padding:54px 60px;white-space:nowrap"><h2 style="font-size:78px">Unlock better video<br>for $9.99 a month!</h2><div style="margin-top:44px"><span style="padding:26px 42px">Maybe later</span><span style="padding:26px 42px">Maybe later</span><span style="padding:26px 42px">Maybe later</span></div></div>') + at(210, 590, 'We don’t have one of these.', 'white-space:nowrap;font:italic 900 84px/1 Saira;color:#5cc8ff')],
  ['rent', R, 'You’re paying|rent *on a|chat app.*', FULL],
  ['finance', O, 'Nobody should|have to finance|*a screen share.*', FULL],
  ['premium', H, 'Our|premium plan:|*there isn’t one.*', FULL],
  // 61 to 70: "do stuff too like "Imagine PAYING to be able to upload a PNG to your banner on your community server""
  // (Matt, 2026-12-12).
  ['imagine-png', Y, 'Imagine *paying*|to upload a PNG|to your own|server.', FULL],
  ['seven-boosts', R, '7 boosts.|*For a JPEG.*', [80, 50, 1420, 500], at(84, 590, 'That’s what a banner for your community costs over there.<br>Ours: pick a picture.', 'font-size:44px;font-weight:700;line-height:1.3;letter-spacing:-.02em')],
  ['chip-in', K, '', FULL, at(80, 64, bubble('guys we need 2 more boosts', 0, 68) + bubble('for what', 1, 68) + bubble('the picture at the top', 0, 68) + bubble('the picture', 1, 68), 'width:1440px;display:flex;flex-direction:column;gap:20px')],
  ['fundraiser', W, '', FULL, at(84, 64, '<div class="fr"><h2>Help our server get a banner</h2><p>We just want to upload a PNG.</p><div class="pb"><i></i></div><footer2><b>5 of 7 boosts</b><span>every month, forever</span></footer2></div>') + at(84, 610, 'Or you could just upload it.', 'white-space:nowrap;font:italic 900 88px/1 Saira;color:#2b3bff')],
  ['how-to-banner', B, '', FULL, at(84, 56, 'How to set a banner', 'font:italic 900 108px/1 Saira') + at(84, 215, '<div class="hw"><h3>There</h3><p>1. Get 7 boosts</p><p>2. Upload the PNG</p><p>3. Keep paying for<br>the PNG</p></div><div class="hw us2"><h3>Here</h3><p>1. Upload the PNG</p></div>', 'width:1432px;display:flex;gap:28px')],
  ['monthly-banner', P, 'Your banner|shouldn’t have|*a monthly fee.*', FULL],
  ['sound-better', G, 'Imagine *paying*|so your friends|sound better.', FULL],
  ['bigger-file', O, 'Imagine *paying*|to send|a bigger file.', FULL],
  ['blurry', N, 'Imagine *paying*|so your|screen share|isn’t *blurry.*', FULL],
  ['blue', H, 'Imagine *paying*|to make a|chat app blue.', FULL],
  // 71 to 80: "i like the ones that have features like discords boost so people know who we're talking about without calling
  // them out directly, do some more like that" (Matt, 2026-12-12). Kyle pays for everything and is nobody.
  ['everyone', P, '@everyone|*please boost|the server.*|We want a banner.', FULL],
  ['bitrate', K, '', FULL, at(84, 56, 'Call sound quality', 'font:italic 900 100px/1 Saira') + at(84, 190, [['2 boosts', 128], ['7 boosts', 256], ['14 boosts', 384], ['Us, 0 boosts', 510]].map(([a, n], i) => `<div class="br ${i === 3 ? 'top' : ''}"><span>${a}</span><i style="width:${Math.round(n * 1.72)}px">${i === 3 ? 'up to ' : ''}${n} kb/s</i></div>`).join(''), 'width:1432px')],
  ['kyle-stopped', R, 'Kyle stopped|boosting.|*Now we all|sound worse.*', FULL],
  ['mods', Y, 'The mods work|for free.|*The banner|doesn’t.*', FULL],
  ['boost-log', N, '', FULL, at(84, 50, [1, 2, 3, 4, 5, 6, 7].map((n) => `<div class="sy"><b>Kyle</b> just boosted the server!</div>`).join('') + '<div class="ms"><b>Kyle</b><span>ok where’s my banner</span></div>', 'width:1432px')],
  ['lost-level', G, 'Your server|lost Level 2.|*Say bye to|the banner.*', FULL],
  ['level-up', B, 'Nobody should|have to level up|*a group chat.*', FULL],
  ['channels', W, '', FULL, at(84, 50, ['general', 'memes', 'please-boost', 'where-did-the-banner-go', 'kyle-please'].map((c, i) => `<div class="cn ${i === 4 ? 'on' : ''}"><em>#</em>${c}</div>`).join(''), 'width:1432px')],
  ['sponsored', O, 'This banner is|brought to you by|*Kyle’s|debit card.*', FULL],
  ['zero-boosts', H, '0 boosts.|*Nice banner.*', [80, 55, 1420, 520], at(84, 610, 'Put a picture on your community. That’s the whole process.', 'font-size:46px;font-weight:700;letter-spacing:-.02em')],
  // 81 to 90: "Do some more like these" (Matt, 2026-12-12), of 71 to 80. More of Kyle.
  ['dm', K, '', FULL, at(80, 64, bubble('hey man love having you in the server', 0, 68) + bubble('is this about the boosts', 1, 68) + bubble('no!! just checking in', 0, 68) + bubble('it’s about the boosts', 0, 68), 'width:1440px;display:flex;flex-direction:column;gap:20px')],
  ['year-in-review', P, '', FULL, at(84, 56, 'Kyle’s year in review', 'white-space:nowrap;font:italic 900 108px/1 Saira') + at(84, 225, [['84', 'boosts'], ['1', 'banner'], ['0', 'thank-yous']].map(([a, b]) => `<div class="yr"><strong>${a}</strong><p>${b}</p></div>`).join(''), 'width:1432px;display:flex;gap:28px')],
  ['declined', R, 'Kyle’s card|got declined.|*The banner has|left the server.*', FULL],
  ['roles', N, '', FULL, at(84, 50, [['Owner', 'made the server', '#ffd91c'], ['Mods', 'run the server', '#1fe07c'], ['Members', 'use the server', '#5cc8ff'], ['Kyle', 'pays for the server', '#ff7ad9']].map(([a, b, c]) => `<div class="ro"><i style="background:${c}"></i><b style="color:${c}">${a}</b><span>${b}</span></div>`).join(''), 'width:1432px')],
  ['raid', Y, '14 boosts for|Level 3.|*It’s a group chat,|not a raid.*', FULL],
  ['who-boosts', W, '', FULL, at(84, 56, 'Who’s boosting this month?', 'white-space:nowrap;font-size:88px;font-weight:850;letter-spacing:-.04em') + at(84, 205, [['Kyle', 97], ['Someone else (Kyle)', 3], ['Me', 0]].map(([a, n]) => `<div class="po"><i style="width:${n}%"></i><span>${a}</span><b>${n}%</b></div>`).join(''), 'width:1432px') + at(84, 655, 'Kyle hasn’t seen this poll yet.', 'font-size:42px;font-weight:600;color:#77736a')],
  ['rules', G, '', FULL, at(84, 50, '#rules', 'font:italic 900 120px/1 Saira') + at(84, 215, ['1. Be nice.', '2. No spam.', '3. Nobody upset Kyle.', '<em>He pays for the banner.</em>'].map((r) => `<div class="ru">${r}</div>`).join(''), 'width:1432px')],
  ['levels', B, '', FULL, at(84, 50, [['Level 1', 'Better sound'], ['Level 2', 'A picture at the top'], ['Level 3', 'Even better sound'], ['Us', 'It’s a chat app. There are no levels.']].map(([a, b], i) => `<div class="lv ${i === 3 ? 'us3' : ''}"><b>${a}</b><span>${b}</span></div>`).join(''), 'width:1432px')],
  ['typing', O, 'Kyle is typing…|*Kyle has seen|his bank app.*', FULL],
  ['free-kyle', H, '*Free Kyle.*', [80, 55, 1420, 500], at(84, 590, 'Move the server. Keep the banner. Give the man his card back.', 'font-size:46px;font-weight:700;letter-spacing:-.02em')],
];
const card = ([, [bg, fg, ac], t, [l, tp, w, h], extra = '', under = null], i) => {
  // Stars may run over a line's end: each line closes and opens its own.
  let on = false;
  const lines = t && t.split('|').map((line) => { let o = on ? '<em>' : ''; for (const c of line) { if (c === '*') { o += on ? '</em>' : '<em>'; on = !on; } else o += c; } return `<div>${o}${on ? '</em>' : ''}</div>`; }).join('');
  return `<div class="card" id="c${i}" style="--bg:${bg};--fg:${fg};--ac:${ac}">${under ? under() : ''}${t ? `<div class="h" style="left:${l}px;top:${tp}px;width:${w}px;height:${h}px"><div class="f">${lines}</div></div>` : ''}${extra}
  <footer><img src="${f('site/art/uplink-logo.webp')}" style="${fg === '#fff' ? '' : 'filter:invert(1)'}"><span>Private group chat and voice</span><b>uplinkmessenger.com</b></footer></div>`;
};
const html = `<!doctype html><meta charset="utf-8"><link href="https://fonts.googleapis.com/css2?family=Saira:ital,wght@0,900;1,900&family=JetBrains+Mono:wght@500;800&display=swap" rel="stylesheet"><style>
@font-face { font-family: Inter; src: url(${f('site/fonts/InterVariable-latin.ttf')}); font-weight: 100 900; }
* { box-sizing: border-box; margin: 0; } body { width: 1600px; background: #000; font-family: Inter; -webkit-font-smoothing: antialiased; }
.card { position: relative; width: 1600px; height: 900px; overflow: hidden; background: var(--bg); color: var(--fg); }
.h { position: absolute; display: flex; align-items: center; } .f { font: italic 900 60px/.92 Saira; letter-spacing: -.015em; text-transform: uppercase; white-space: nowrap; width: max-content; }
em { font-style: inherit; color: var(--ac); } .a { position: absolute; }
footer { position: absolute; left: 80px; right: 80px; bottom: 44px; display: flex; align-items: center; gap: 26px; font-size: 30px; font-weight: 600; } footer img { height: 78px; } footer b { margin-left: auto; font-size: 40px; font-weight: 800; letter-spacing: -.02em; }
.red { font: italic 900 130px/1.14 Saira; text-transform: uppercase; white-space: nowrap; } .red s { background: #0b0b0b; color: transparent; text-decoration: none; border-radius: 6px; line-height: .8; display: inline-block; height: .8em; vertical-align: -.02em; }
.ln { font: italic 900 92px/1 Saira; border-bottom: 7px solid #0b0b0b; padding: 6px 0 4px; margin-bottom: 18px; }
.ci { position: absolute; inset: -20px; font: 500 34px/1.3 'JetBrains Mono'; color: rgba(210,255,77,.2); word-break: break-all; -webkit-mask: linear-gradient(#000 70%, transparent 84%); }
.id { width: 500px; height: 330px; border-radius: 28px; background: #fff; color: #0b0b0b; padding: 26px; box-shadow: 0 30px 60px rgba(0,0,0,.3); position: relative; } .id header { font-weight: 800; font-size: 26px; letter-spacing: .08em; } .idf { position: absolute; left: 26px; top: 80px; width: 180px; height: 216px; border-radius: 14px; background: #ffd91a; display: grid; place-items: center; } .idl { position: absolute; left: 234px; top: 88px; right: 26px; } .idl i { display: block; height: 34px; border-radius: 6px; background: #0b0b0b; margin-bottom: 20px; }
.mail { width: 1280px; background: #fff; border-radius: 26px; padding: 40px 48px; box-shadow: 0 30px 70px rgba(0,0,0,.2); } .mail header { display: flex; justify-content: space-between; font-size: 32px; color: #666; } .mail header b { color: #0b0b0b; } .mail h2 { font-size: 68px; line-height: 1.08; letter-spacing: -.03em; margin: 22px 0; } .mail p { font-size: 34px; color: #666; }
.fm { width: 1000px; font-size: 54px; font-weight: 800; padding: 15px 34px; border-radius: 18px; border: 5px solid #0b0b0b; margin-bottom: 16px; } .fm.off { opacity: .32; text-decoration: line-through; text-decoration-thickness: 7px; } .fm.on { background: #2b3bff; border-color: #2b3bff; color: #fff; }
.b { align-self: flex-start; background: #26262c; padding: 24px 44px; border-radius: 52px 52px 52px 14px; font-weight: 700; letter-spacing: -.02em; } .b.me { align-self: flex-end; background: #d2ff4d; color: #0b0b0b; border-radius: 52px 52px 14px 52px; }
.pl { position: relative; border-radius: 26px; background: #7dffcf; color: #06121f; font-size: 76px; padding: 26px 44px; margin-bottom: 24px; font-weight: 900; } .pl::after { content: "100%"; position: absolute; right: 44px; }
.dg { width: 1100px; background: #15263a; border-radius: 36px; padding: 60px 64px; box-shadow: 0 40px 90px rgba(0,0,0,.6); } .dg h2 { font-size: 92px; line-height: 1.02; letter-spacing: -.035em; } .dg p { font-size: 40px; opacity: .7; margin: 28px 0 46px; } .dg div { display: flex; gap: 24px; } .dg span { font-size: 46px; font-weight: 800; padding: 26px 48px; border-radius: 20px; background: #2a4059; } .dg .go { background: #f0263c; }
.sr { width: 1432px; display: flex; align-items: center; gap: 30px; background: #fff; border: 6px solid #0b0b0b; border-radius: 80px; padding: 34px 48px; font-size: 72px; font-weight: 600; letter-spacing: -.03em; } .sr i { width: 6px; height: 78px; background: #2b3bff; margin-left: -18px; }
table { width: 1432px; border-collapse: collapse; font-size: 50px; font-weight: 700; letter-spacing: -.02em; } th, td { padding: 25px 28px; text-align: center; border-bottom: 5px solid #0b0b0b; } th { font: italic 900 56px/1 Saira; } td:first-child { text-align: left; padding-left: 0; } .us { background: #2b3bff; color: #fff; font-weight: 900; } tr:last-child td { font: italic 900 76px/1 Saira; border: 0; }
.ti { display: flex; align-items: stretch; height: 152px; margin-bottom: 14px; background: #14263a; font-size: 54px; font-weight: 750; letter-spacing: -.02em; } .ti b { width: 170px; display: grid; place-items: center; color: #06121f; font: 900 100px/1 Saira; margin-right: 40px; } .ti span { align-self: center; }
/* 69 says so itself. */ #c68 .f div:last-child em { display: inline-block; filter: blur(9px); }
.bk { display: flex; justify-content: space-between; font-size: 58px; font-weight: 650; letter-spacing: -.025em; padding: 26px 30px; border-bottom: 4px solid rgba(0,0,0,.16); } .bk.hot { background: #e5172d; color: #fff; font-weight: 850; border: 0; }
.pc { flex: 1; height: 520px; border-radius: 34px; background: #fff; color: #0b0b0b; padding: 44px 40px; } .pc h3 { font: italic 900 64px/1 Saira; color: #4b1fe0; } .pc strong { display: block; font: 900 190px/1 Saira; margin: 24px 0 26px; letter-spacing: -.03em; } .pc p { font-size: 44px; font-weight: 750; line-height: 1.15; letter-spacing: -.02em; }
.fr { width: 1432px; background: #fff; border-radius: 32px; padding: 50px 56px; box-shadow: 0 24px 60px rgba(0,0,0,.14); } .fr h2 { font-size: 84px; letter-spacing: -.035em; } .fr p { font-size: 44px; color: #555; margin: 14px 0 44px; } .pb { height: 48px; border-radius: 24px; background: #e4e1d8; overflow: hidden; } .pb i { display: block; height: 100%; width: 71.4%; background: #12b85f; } footer2 { display: flex; justify-content: space-between; margin-top: 26px; font-size: 46px; } footer2 span { color: #555; }
.hw { flex: 1; height: 520px; border-radius: 34px; background: rgba(255,255,255,.13); padding: 40px 46px; } .hw h3 { font: italic 900 76px/1 Saira; margin-bottom: 26px; } .hw p { font-size: 56px; font-weight: 750; line-height: 1.12; letter-spacing: -.025em; margin-bottom: 22px; } .us2 { background: #7dffcf; color: #06121f; }
.br { display: flex; align-items: center; height: 122px; font-size: 48px; font-weight: 750; letter-spacing: -.02em; } .br span { width: 390px; white-space: nowrap; } .br i { font-style: normal; height: 94px; display: flex; align-items: center; padding-left: 26px; background: #2b2b33; border-radius: 12px; white-space: nowrap; font-size: 42px; } .br.top i { background: #d2ff4d; color: #0b0b0b; font-weight: 900; } .br.top span { color: #d2ff4d; }
.sy { font-size: 48px; font-weight: 550; line-height: 1; padding: 11px 0; color: rgba(255,255,255,.72); letter-spacing: -.02em; } .sy::before { content: "→"; color: #ff7ad9; font-weight: 900; margin-right: 22px; } .sy b { color: #ff7ad9; } .ms { margin-top: 22px; } .ms b { display: block; font-size: 42px; color: #5cc8ff; } .ms span { font-size: 92px; font-weight: 800; letter-spacing: -.035em; line-height: 1.1; }
.cn { font-size: 82px; font-weight: 750; letter-spacing: -.035em; padding: 12px 34px; margin-bottom: 12px; border-radius: 20px; color: #77736a; line-height: 1.16; } .cn em { color: #b3aea2; margin-right: 24px; } .cn.on { background: #2b3bff; color: #fff; } .cn.on em { color: rgba(255,255,255,.6); }
.yr { flex: 1; height: 490px; border-radius: 34px; background: #fff; color: #0b0b0b; padding: 60px 44px; } .yr strong { display: block; font: 900 260px/1 Saira; color: #4b1fe0; letter-spacing: -.03em; } .yr p { font-size: 60px; font-weight: 800; letter-spacing: -.03em; margin-top: 30px; white-space: nowrap; }
.ro { display: flex; align-items: center; height: 164px; letter-spacing: -.03em; } .ro i { width: 56px; height: 56px; border-radius: 50%; margin-right: 38px; } .ro b { font-size: 88px; font-weight: 850; width: 480px; } .ro span { font-size: 66px; font-weight: 600; color: rgba(255,255,255,.8); }
.po { position: relative; height: 122px; margin-bottom: 20px; border-radius: 22px; background: #e4e1d8; overflow: hidden; display: flex; align-items: center; justify-content: space-between; padding: 0 38px; font-size: 56px; letter-spacing: -.025em; } .po i { position: absolute; left: 0; top: 0; bottom: 0; background: #ffd91c; } .po span, .po b { position: relative; font-weight: 800; }
.ru { font-size: 92px; font-weight: 800; letter-spacing: -.04em; line-height: 1.22; } .ru em { font-style: normal; color: #fff; padding-left: 92px; }
.lv { display: flex; align-items: center; height: 148px; border-radius: 26px; background: rgba(255,255,255,.13); margin-bottom: 18px; padding: 0 42px; } .lv b { font: italic 900 68px/1 Saira; width: 330px; } .lv span { font-size: 56px; font-weight: 700; letter-spacing: -.03em; white-space: nowrap; } .lv.us3 { background: #7dffcf; color: #06121f; }
.wh { font-size: 40px; font-weight: 800; opacity: .55; }
.rc { width: 470px; background: #fff; color: #0b0b0b; padding: 40px 38px 46px; font: 800 33px/1.3 'JetBrains Mono'; box-shadow: 0 30px 60px rgba(0,0,0,.35); } .rc h3 { text-align: center; font: italic 900 64px/1 Saira; border-bottom: 5px dashed #0b0b0b; padding-bottom: 22px; margin-bottom: 24px; } .rc p { display: flex; justify-content: space-between; padding: 8px 0; } .rc .tt { border-top: 5px dashed #0b0b0b; margin-top: 16px; padding-top: 22px; font-size: 46px; } .rc em { display: block; text-align: center; margin-top: 22px; font-style: normal; color: #0b0b0b; font-size: 28px; }
</style>${ALL.map(card).join('')}`;
(async () => {
  const only = process.env.ONLY?.split(',').map(Number);
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1600, height: 900 }, deviceScaleFactor: 1.5 });
  const tmp = path.join(__dirname, '.draw.html');
  fs.writeFileSync(tmp, html);
  await page.goto('file://' + tmp);
  await page.evaluate(() => document.fonts.ready);
  // Each line of text as big as its box lets it be.
  await page.evaluate(() => { for (const h of document.querySelectorAll('.h')) { const t = h.firstElementChild, s = Math.min(h.clientWidth / t.offsetWidth, h.clientHeight / t.offsetHeight) * 60; t.style.fontSize = Math.floor(s) + 'px'; } });
  await page.waitForTimeout(300);
  for (let i = 0; i < ALL.length; i++) if (!only || only.includes(i + 1)) await page.locator('#c' + i).screenshot({ path: path.join(__dirname, `${String(i + 1).padStart(2, '0')}-${ALL[i][0]}.png`) });
  fs.unlinkSync(tmp);
  await browser.close();
  console.log(ALL.length);
})();
