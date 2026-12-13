// Three "Break Uplink!" emails to choose from (Matt, 2026-12-12: "brainstorm a few different emails to try to get people
// to use the phone on the website to break uplink maybe title the email "break uplink!" and report our fixes with the
// audit on the email too", then "make a few email htmls like we did before and give them to me to see"):
//
//   a-scoreboard: we found 129, find #130          b-dare: the live phone, try to break it          c-crash-test: the job ad
//
// Each is written as <name>.html (pictures from img/, notes kept) and <name>.emailoctopus.html (pictures at their
// hosted addresses, notes out), with <name>.txt holding the subject, the preview and the plain text. The audit's words
// are site/audit/'s (2026-12-12): nothing more than that page says, and nothing of the second check's new findings.
//
//   node email/2026-12-break-email/build.cjs
//
const fs = require('fs');
const path = require('path');
const DIR = __dirname;
const HOSTED = 'https://satellite.im/email/2026-12-break/';
const SITE = 'https://uplinkmessenger.com/';
const PHONE = SITE + '#top', AUDIT = SITE + 'audit/', ALPHA = SITE + 'docs/alpha/';

const MONO = "font-family:ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;";
const SAIRA = "font-family:'Saira', 'Arial Black', 'Helvetica Neue', Arial, sans-serif; font-style:italic; font-weight:900;";
const SANS = "font-family:-apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, 'Helvetica Neue', Arial, sans-serif;";
const sp = (h) => `<div style="height:${h}px; line-height:${h}px; font-size:0;">&nbsp;</div>`;

// What the audit found and fixed, in plain words, from the Audit page.
const STATS = [['7', 'Parts audited'], ['129', 'Things found'], ['0', 'Ways found to read your messages']];
const FIXES = [
  ['key-round', 'A key for each direction', 'Each side of a conversation now seals with its own key, and the app refuses a message it has already received. In Uplink 0.13.62 and later.'],
  ['wifi', 'All 20 relays updated', 'Fixes for all twenty medium findings in the relays, most of them ways a stranger could crowd other people out. Live on every one.'],
  ['shield', 'Nobody can post as you', 'The one high-risk finding: in spaces built with our developer kit, a member could post under someone else&rsquo;s name. Every message is now signed by its writer.'],
  ['lock', 'Your relay stays yours', 'A relay you host from the app can&rsquo;t be filled by one stranger, and fake packets can&rsquo;t shut a friend out.'],
];
const HONEST = 'These reviews were done by AI, and every fix is now being checked a second time by a different reviewer. That check has found some fixes that need more work and some new problems, high-risk ones among them. We&rsquo;re fixing them now and will publish the details once the fixes reach everyone. An outside audit by people is still planned.';
const RULE = 'Find bugs, don&rsquo;t flood: the calls on the home page share a server with real people&rsquo;s calls.';

function build(v) {
  const A = v.accent, ink = v.ink || '#ffffff';
  const kicker = (t) => `<p style="margin:0; ${MONO} font-size:12px; line-height:16px; letter-spacing:.14em; text-transform:uppercase; color:${A};">${t}</p>`;
  const h2 = (a, b, mb = 14) => `<h2 class="h2" style="margin:0 0 ${mb}px; ${SAIRA} font-size:30px; line-height:1.02; letter-spacing:-.01em; text-transform:uppercase; color:#ffffff;">${a}${b ? `<br><span style="color:${A};">${b}</span>` : ''}</h2>`;
  const lede = (t, mb = 20) => `<p style="margin:0 0 ${mb}px; ${SANS} font-size:16px; line-height:1.6; color:#c6c6cb;">${t}</p>`;
  const small = (t, mb = 0) => `<p style="margin:0 0 ${mb}px; ${SANS} font-size:13px; line-height:1.6; color:#8a8a8f;">${t}</p>`;
  const check = (t, last) => `<p style="margin:0 0 ${last ? 0 : 9}px; ${SANS} font-size:14px; line-height:1.5; color:#e9e9ec;"><img src="img/check-${v.key}.png" width="16" height="16" alt="" style="display:inline-block; vertical-align:-3px; margin-right:8px; border:0;">${t}</p>`;
  const checks = (l) => l.map((t, i) => check(t, i === l.length - 1)).join('\n        ');
  const more = (href, t) => `<p style="margin:22px 0 0; ${SANS} font-size:15px; line-height:1.4;"><a href="${href}" style="color:#ffffff; font-weight:700; text-decoration:underline; text-decoration-color:${A}; text-underline-offset:4px;">${t}</a><span style="color:${A};">&nbsp;&rarr;</span></p>`;
  const card = (inner, border = '#2a2a31') => `
  <tr><td class="gutter" style="padding:0 16px 20px;">
    <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" bgcolor="#0c0c10" style="background:#0c0c10; border:1px solid ${border}; border-radius:14px; border-collapse:separate;">
      <tr><td class="pad" style="padding:26px 28px 28px;">${inner}
      </td></tr>
    </table>
  </td></tr>`;
  const way = ([b, name, how], last) => `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="margin:0 0 ${last ? 0 : 18}px;"><tr>
          <td width="62" valign="top" style="width:62px; padding-top:1px;"><img src="img/badge-${b}-${v.key}.png" width="52" height="46" alt="" style="display:block; border:0;"></td>
          <td valign="top"><p style="margin:0 0 4px; ${SANS} font-size:15px; line-height:1.4; font-weight:700; color:#ffffff;">${name}</p><p style="margin:0; ${SANS} font-size:14px; line-height:1.55; color:#c6c6cb;">${how}</p></td>
        </tr></table>`;
  const ways = (l) => l.map((w, i) => way(w, i === l.length - 1)).join('\n        ');
  const button = (href, t, solid) => `<td class="btn-col btn-mid" valign="top" style="padding:0 6px;"><table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr>
            <td class="btn"${solid ? ` bgcolor="${A}"` : ''} style="${solid ? `background:${A}; border:1px solid ${A};` : 'border:1px solid #55555c;'} border-radius:5px;">
              <a href="${href}" style="display:inline-block; padding:13px 24px; ${SAIRA} font-size:16px; line-height:20px; letter-spacing:.03em; text-transform:uppercase; color:${solid ? ink : '#ffffff'}; text-decoration:none;">${t}</a>
            </td></tr></table></td>`;
  const buttons = (a, b) => `<table role="presentation" cellpadding="0" cellspacing="0" border="0" align="center" style="margin:0 auto;"><tr>${button(...a, true)}${b ? button(...b, false) : ''}</tr></table>`;
  const stats = () => `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="border-top:1px solid #2a2a31; border-bottom:1px solid #2a2a31;"><tr>
      ${STATS.map(([n, l], i) => `<td width="33%" valign="top" style="width:33%; padding:16px 0 14px ${i ? 14 : 0}px;${i ? ' border-left:1px solid #2a2a31;' : ''}"><p class="stat" style="margin:0 0 4px; ${SAIRA} font-size:30px; line-height:1; color:${A};">${n}</p><p style="margin:0; ${MONO} font-size:10px; line-height:14px; letter-spacing:.12em; text-transform:uppercase; color:#8a8a8f;">${l}</p></td>`).join('')}
    </tr></table>`;
  const T = { kicker, h2, lede, small, checks, more, card, ways, buttons, stats, A };
  const NOTES = `<!--
  ${v.note}
  Subject:    ${v.subject}
  Preheader:  ${v.preview}
  Pictures are drawn by draw.cjs (the app's icon kit, the live home page, two Break Uplink posts); none is generated art.
  Before sending: copy img/ to site/email/2026-12-break/ and deploy the site, or the pictures don't load.
  ${v.name}.emailoctopus.html is this with the pictures at full addresses and the notes out.
-->`;
  const html = `<!doctype html>
<html lang="en" xmlns:v="urn:schemas-microsoft-com:vml" xmlns:o="urn:schemas-microsoft-com:office:office">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="x-apple-disable-message-reformatting">
<meta name="format-detection" content="telephone=no, date=no, address=no, email=no">
<meta name="color-scheme" content="dark">
<meta name="supported-color-schemes" content="dark">
<title>${v.subject}</title>
@@NOTES@@
<!--[if mso]>
<xml><o:OfficeDocumentSettings><o:AllowPNG/><o:PixelsPerInch>96</o:PixelsPerInch></o:OfficeDocumentSettings></xml>
<style>h1, h2, h3, p, a, td { font-family: Arial, sans-serif !important; }</style>
<![endif]-->
<link href="https://fonts.googleapis.com/css2?family=Saira:ital,wght@1,800;1,900&display=swap" rel="stylesheet">
<style>
  html, body { margin: 0 !important; padding: 0 !important; width: 100% !important; background: #040406; }
  body { -webkit-text-size-adjust: 100%; -ms-text-size-adjust: 100%; }
  table { border-spacing: 0; mso-table-lspace: 0; mso-table-rspace: 0; } td { padding: 0; }
  img { border: 0; outline: none; text-decoration: none; -ms-interpolation-mode: bicubic; } a { text-decoration: none; }
  a[x-apple-data-detectors] { color: inherit !important; text-decoration: none !important; }
  .btn { transform: skewX(-10deg); } .btn a { transform: skewX(10deg); }
  @media only screen and (max-width: 620px) {
    .gutter { padding-left: 12px !important; padding-right: 12px !important; } .pad { padding-left: 20px !important; padding-right: 20px !important; }
    .h1 { font-size: 36px !important; } .h2 { font-size: 25px !important; } .stat { font-size: 24px !important; }
    .btn-col { display: block !important; width: 100% !important; padding: 0 0 12px !important; } .btn-mid table { margin: 0 auto !important; }
  }
</style>
</head>
<body style="margin:0; padding:0; background:#040406;">
<div style="display:none; max-height:0; max-width:0; overflow:hidden; opacity:0; color:transparent; font-size:1px; line-height:1px; mso-hide:all;">
  ${v.preview}
  &#847;&zwnj;&nbsp;&#847;&zwnj;&nbsp;&#847;&zwnj;&nbsp;&#847;&zwnj;&nbsp;&#847;&zwnj;&nbsp;&#847;&zwnj;&nbsp;&#847;&zwnj;&nbsp;&#847;&zwnj;&nbsp;&#847;&zwnj;&nbsp;&#847;&zwnj;&nbsp;
</div>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" bgcolor="#040406" style="background:#040406;">
<tr><td align="center" style="padding:0 0 44px;">
<!--[if mso]><table role="presentation" width="600" align="center" cellpadding="0" cellspacing="0" border="0"><tr><td><![endif]-->
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="max-width:600px; margin:0 auto;">

  <tr><td class="gutter" style="padding:26px 16px 14px;">
    <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr>
      <td align="left" valign="middle"><a href="${SITE}" style="text-decoration:none;"><img src="img/logo.png" width="84" height="64" alt="Uplink" style="display:block; width:84px; height:auto; border:0;"></a></td>
      <td align="right" valign="middle" style="${MONO} font-size:11px; line-height:16px; letter-spacing:.14em; text-transform:uppercase; color:#8a8a8f;">Break Uplink!</td>
    </tr></table>
  </td></tr>

  <tr><td class="gutter" style="padding:0 16px 6px;">
    <a href="${PHONE}" style="text-decoration:none;"><img src="img/${v.hero}" width="568" alt="${v.heroAlt}" style="display:block; width:100%; max-width:568px; height:auto; border:0; border-radius:12px;"></a>
  </td></tr>

  <tr><td class="gutter pad" style="padding:30px 28px 26px;">
    <table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td width="40" height="3" bgcolor="${A}" style="width:40px; height:3px; line-height:3px; font-size:0; background:${A};">&nbsp;</td></tr></table>
    ${sp(18)}
    ${kicker(v.kicker)}
    ${sp(12)}
    <h1 class="h1" style="margin:0 0 14px; ${SAIRA} font-size:44px; line-height:1.0; letter-spacing:-.01em; text-transform:uppercase; color:#ffffff;">${v.h1[0]}<br><span style="color:${A};">${v.h1[1]}</span></h1>
    ${v.top(T)}
  </td></tr>
${v.body(T)}
  <tr><td class="gutter pad" align="center" style="padding:22px 28px 0; text-align:center;">
    <p style="margin:0 0 12px; ${SANS} font-size:13px; line-height:1.6; color:#8a8a8f;">
      <a href="${SITE}" style="color:#c6c6cb; text-decoration:underline;">uplinkmessenger.com</a> &nbsp;&middot;&nbsp;
      <a href="https://x.com/UplinkMessenger" style="color:#c6c6cb; text-decoration:underline;">@UplinkMessenger on X</a> &nbsp;&middot;&nbsp;
      <a href="https://github.com/UplinkMessenger" style="color:#c6c6cb; text-decoration:underline;">Source on GitHub</a>
    </p>
    <p style="margin:0 0 6px; ${SANS} font-size:12px; line-height:1.6; color:#6f6f75;">You&rsquo;re getting this because you asked to hear what&rsquo;s next for Uplink. <a href="{{UnsubscribeURL}}" style="color:#8a8a8f; text-decoration:underline;">Unsubscribe</a></p>
    <p style="margin:0; ${SANS} font-size:12px; line-height:1.6; color:#6f6f75;">{{SenderInfo}}</p>
  </td></tr>
</table>
<!--[if mso]></td></tr></table><![endif]-->
</td></tr>
</table>
</body>
</html>
`;
  fs.writeFileSync(path.join(DIR, `${v.name}.html`), html.replace('@@NOTES@@', NOTES));
  fs.writeFileSync(path.join(DIR, `${v.name}.emailoctopus.html`), html.replace('@@NOTES@@\n', '').replaceAll('src="img/', `src="${HOSTED}`));
  const plain = (s) => s.replace(/<br>/g, '\n').replace(/<[^>]+>/g, '').replace(/&rsquo;/g, '’').replace(/&lsquo;/g, '‘').replace(/&ldquo;/g, '“').replace(/&rdquo;/g, '”').replace(/&nbsp;/g, ' ').replace(/&mdash;/g, '—').replace(/&rarr;/g, '→').replace(/&middot;/g, '·').replace(/&amp;/g, '&');
  fs.writeFileSync(path.join(DIR, `${v.name}.txt`), `SUBJECT\n${v.subject}\n\nPREVIEW\n${v.preview}\n\nPLAIN TEXT\n${plain(v.plain)}\n\nuplinkmessenger.com · @UplinkMessenger on X · github.com/UplinkMessenger\nYou're getting this because you asked to hear what's next for Uplink. Unsubscribe: {{UnsubscribeURL}}\n{{SenderInfo}}\n`);
}

const fixesCard = (T, title = ['What we fixed', 'this week.']) => T.card(`
        ${T.kicker('The audit')}
        ${sp(12)}
        ${T.h2(...title, 18)}
        ${T.stats()}
        ${sp(24)}
        ${T.ways(FIXES)}
        ${sp(22)}
        ${T.small(HONEST)}
        ${T.more(AUDIT, 'Every finding and its fix, in plain words')}`);
const TRY = ['Say something odd: long, short, emoji, another language', 'Pick a strange name and see what happens', 'Start a call, send the code to a friend, try it on your phone', 'Open it on two devices at once'];
const FIXES_PLAIN = FIXES.map(([, n, h]) => `- ${n}: ${h}`).join('\n');

// A: the scoreboard. Short. The hook is the audit's own number.
build({
  name: 'a-scoreboard', key: 'blue', accent: '#5cc8ff', ink: '#06121a', hero: 'found-130.jpg',
  heroAlt: 'We found 129. Find #130. We audited our own community chat, sealed end to end. Now it’s your turn.',
  note: 'A: the scoreboard. We found 129 problems in our own app; find number 130, on the phone on the home page.',
  subject: 'Break Uplink! (129 down, your turn)',
  preview: 'We found 129 problems in our own app and fixed them in public. There’s a live phone on our home page. Find #130.',
  kicker: 'Break Uplink!', h1: ['Your turn.', 'Break it.'],
  top: (T) => `${T.lede('We went through every part of Uplink looking for our own holes, and fixed what we found in public. Now it&rsquo;s your turn. Our new home page has a live phone on it, running the real chat. Say something, start a call, and try to break it.', 24)}
    ${T.buttons([PHONE, 'Open the phone'], [AUDIT, 'See the audit'])}
    ${sp(18)}
    ${T.small(RULE)}`,
  body: (T) => fixesCard(T, ['129 found.', 'Here&rsquo;s what we did.']) + T.card(`
        ${T.kicker('Found something?')}
        ${sp(12)}
        ${T.h2('Tell us.', 'We fix fast.')}
        ${T.lede('Say it right there in the phone&rsquo;s chat, or join the Alpha Testers circle in the app. Fixes often go out the same day.', 0)}
        ${T.more(ALPHA, 'Join the alpha testers')}`),
  plain: `BREAK UPLINK!
Your turn. Break it.

We went through every part of Uplink looking for our own holes, and fixed what we found in public. Now it's your turn. Our new home page has a live phone on it, running the real chat. Say something, start a call, and try to break it.

Open the phone: ${PHONE}
See the audit: ${AUDIT}

${RULE}


129 FOUND. HERE'S WHAT WE DID.
7 parts audited · 129 things found · 0 ways found to read your messages

${FIXES_PLAIN}

${HONEST}

Every finding and its fix: ${AUDIT}


FOUND SOMETHING? TELL US. WE FIX FAST.
Say it right there in the phone's chat, or join the Alpha Testers circle in the app. Fixes often go out the same day.
Join the alpha testers: ${ALPHA}`,
});

// B: the dare. The live phone first, what to try, then the audit.
build({
  name: 'b-dare', key: 'lime', accent: '#d2ff4d', ink: '#0b0b0b', hero: 'phone.jpg',
  heroAlt: 'Uplink’s new home page, with a live phone on it: say something to the world.',
  note: 'B: the dare. The live phone on the new home page first, what to try on it, then the audit.',
  subject: 'Break Uplink!',
  preview: 'There’s a live phone on our new home page. Say something to the world, then try to break it.',
  kicker: 'Our new home page has a live phone on it', h1: ['This phone is live.', 'Break it.'],
  top: (T) => `${T.lede('The phone on uplinkmessenger.com isn&rsquo;t a picture. It&rsquo;s the real Uplink chat, and whatever you send shows up in the app for everyone in the Alpha Testers circle. No download and no account. Go and give it a hard time.', 24)}
    ${T.buttons([PHONE, 'Try to break it'])}`,
  body: (T) => T.card(`
        ${T.kicker('Five minutes, tops')}
        ${sp(12)}
        ${T.h2('Things to try.', '', 18)}
        ${T.checks(TRY)}
        ${sp(20)}
        ${T.small(RULE + ' If something breaks, say so in the chat. We&rsquo;re reading it.')}`) + fixesCard(T, ['We tried first.', 'Here&rsquo;s what we fixed.']),
  plain: `BREAK UPLINK!
This phone is live. Break it.

The phone on uplinkmessenger.com isn't a picture. It's the real Uplink chat, and whatever you send shows up in the app for everyone in the Alpha Testers circle. No download and no account. Go and give it a hard time.

Try to break it: ${PHONE}


THINGS TO TRY (FIVE MINUTES, TOPS)
${TRY.map((t) => '- ' + t).join('\n')}

${RULE} If something breaks, say so in the chat. We're reading it.


WE TRIED FIRST. HERE'S WHAT WE FIXED.
7 parts audited · 129 things found · 0 ways found to read your messages

${FIXES_PLAIN}

${HONEST}

Every finding and its fix: ${AUDIT}`,
});

// C: the crash test. A job ad, with the last crash test's results.
build({
  name: 'c-crash-test', key: 'yellow', accent: '#ffd23f', ink: '#0b0b0b', hero: 'crash-test.jpg',
  heroAlt: 'Crash test humans wanted. Chat, voice rooms and screen sharing for communities, sealed end to end. Drive it into a wall for us.',
  note: 'C: the crash test. A job ad for testers, and what the last crash test (the audit) found.',
  subject: 'Break Uplink! Crash test humans wanted',
  preview: 'The job: press everything on our home page and tell us what falls off. No download, no experience needed.',
  kicker: 'Now hiring', h1: ['Your shift', 'starts now.'],
  top: (T) => `${T.lede('There&rsquo;s a live Uplink phone on our new home page, and we need people to drive it into a wall. You&rsquo;ll be great at it.', 24)}
    ${T.ways([
      ['bug', 'The job', 'Press everything on the phone. Send weird messages, start a call, try it on two devices. Tell us what falls off.'],
      ['triangle-alert', 'The rules', 'Find bugs, don&rsquo;t flood. The calls on the home page share a server with real people&rsquo;s calls.'],
      ['users', 'The pay', 'Nothing. But your bug gets fixed fast, often the same day, and you get to say you broke it.'],
    ])}
    ${sp(26)}
    ${T.buttons([PHONE, 'Start your shift'], [ALPHA, 'Join the testers'])}`,
  body: (T) => fixesCard(T, ['The last crash test', 'found 129 things.']),
  plain: `BREAK UPLINK!
Your shift starts now.

There's a live Uplink phone on our new home page, and we need people to drive it into a wall. You'll be great at it.

- The job: Press everything on the phone. Send weird messages, start a call, try it on two devices. Tell us what falls off.
- The rules: Find bugs, don't flood. The calls on the home page share a server with real people's calls.
- The pay: Nothing. But your bug gets fixed fast, often the same day, and you get to say you broke it.

Start your shift: ${PHONE}
Join the testers: ${ALPHA}


THE LAST CRASH TEST FOUND 129 THINGS.
7 parts audited · 129 things found · 0 ways found to read your messages

${FIXES_PLAIN}

${HONEST}

Every finding and its fix: ${AUDIT}`,
});
console.log('written');
