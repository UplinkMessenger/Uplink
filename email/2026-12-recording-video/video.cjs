// A short video for X of Record call's tracks and mixer (Matt, 2026-12-13: "put together a video in the same way we build
// the pictures for twitter showing off the multi track recording features in uplink"). The look is the pictures'
// (email/2026-12-building/draw.cjs): near black, one accent, Saira, the app's own icon kit. The two screens are the app's
// own paint (site/shots/record-timeline.webp and record-mixer.webp, 2560 by 1248). The only motion added is a camera
// over them and the waveforms growing up to a playhead, as they do while a call is recorded. Every claim is from
// site/docs/record-call.md. Drawn frame by frame (R(t) below), so each run is the same; 1920 by 1080 at 30 fps, H.264.
//
//   PW=<a node_modules folder>/playwright node email/2026-12-recording-video/video.cjs        FRAMES=0,150,400 stills only
//
const fs = require('fs'), path = require('path'), { spawn } = require('child_process');
const { ic, f, chromium } = require('../2026-12-building/draw.cjs');
const OUT = __dirname, FPS = 30, LEN = 27;
const AC = '255,92,108'; // the record red

const pin = (id, icon, b, small, style) => `<div class="pin" id="${id}" style="${style}"><span class="i">${ic(icon)}</span><span><b>${b}</b><small>${small}</small></span></div>`;
// [from, to, headline's two lines (the second in the accent), the line under it]
const SCENES = [
  [-1, 6.2, ['One call in.', 'Eight tracks out.'], 'Record a call in Uplink and get one MP4, with everyone mixed and a named track for every voice.'],
  [6.2, 11.6, ['Mute one.', 'Solo another.'], 'Every voice has its own mute and solo, while you’re still talking.'],
  [11.6, 17, ['A fader', 'for every voice.'], 'Switch to the mixer to set how loud each person is in the mix.'],
  [17, 22, ['Too loud?', 'Fix it after.'], 'Open the recording, pull one fader down and save a new mix. The first one stays as it was.'],
];
const FACTS = [['user-check', 'Everyone’s asked first', 'nobody’s in it without a yes'], ['audio-lines', 'One MP4', 'a named track per voice'], ['wallet', 'Free plugin', 'no paid plan']];

const css = `
  @font-face { font-family: Inter; src: url(${f('site/fonts/InterVariable-latin.ttf')}); font-weight: 100 900; }
  * { box-sizing: border-box; margin: 0; }
  body { width: 1600px; height: 900px; overflow: hidden; background: #050506; color: #fff; font-family: Inter, system-ui, sans-serif; -webkit-font-smoothing: antialiased; }
  .shot { --a: rgb(${AC}); position: relative; width: 1600px; height: 900px; overflow: hidden; background:
      radial-gradient(820px 660px at 1180px 430px, rgba(${AC},.2), transparent 72%),
      radial-gradient(900px 500px at 0% 112%, rgba(${AC},.1), transparent 70%),
      radial-gradient(1.2px 1.2px at 22px 22px, rgba(255,255,255,.13) 45%, transparent 55%) 0 0 / 44px 44px, #050506; }
  .shot > * { position: absolute; }
  .brand { left: 84px; top: 60px; display: flex; align-items: center; gap: 26px; } .brand img { height: 70px; } .brand i { width: 2px; height: 50px; background: rgba(255,255,255,.28); }
  .brand b { font-size: 24px; font-weight: 700; display: block; } .brand small { display: block; margin-top: 4px; font-size: 16px; color: rgba(255,255,255,.62); }
  .rec { left: 1290px; top: 74px; display: flex; align-items: center; gap: 12px; font: 800 20px/1 Inter; letter-spacing: .14em; color: var(--a); } .rec u { width: 16px; height: 16px; border-radius: 50%; background: var(--a); }
  .copy { left: 84px; top: 190px; width: 600px; height: 520px; }
  .scene { position: absolute; inset: 0; display: flex; flex-direction: column; justify-content: center; }
  h1 { font: italic 900 70px/1 Saira; letter-spacing: -.012em; white-space: nowrap; margin-left: -4px; } h1 span { display: block; } h1 span:last-child { color: var(--a); }
  .sub { margin-top: 30px; font-size: 25px; line-height: 1.45; color: rgba(255,255,255,.8); max-width: 560px; }
  .scr { left: 720px; top: 150px; width: 820px; height: 600px; border-radius: 20px; overflow: hidden; background: #1b1b1e;
      box-shadow: 0 0 0 1.5px rgba(${AC},.4), 0 40px 90px rgba(0,0,0,.75); }
  .cam { position: absolute; left: 0; top: 0; width: 2560px; height: 1248px; transform-origin: 0 0; }
  .cam img { position: absolute; left: 0; top: 0; width: 2560px; height: 1248px; }
  .cover { position: absolute; top: 172px; right: 0; height: 1076px; background: #1c1c1f; }
  .head { position: absolute; left: 0; width: 6px; top: 96px; height: 1152px; background: #ff4d4d; box-shadow: 0 0 18px rgba(255,77,77,.8); }
  .ring { position: absolute; border: 6px solid #fff; border-radius: 14px; box-shadow: 0 0 0 6px rgba(${AC},.55), 0 0 40px rgba(${AC},.6); }
  .pin { z-index: 4; display: flex; align-items: center; gap: 18px; padding: 16px 30px 16px 18px; border-radius: 20px; background: #101013; box-shadow: 0 0 0 1.5px rgba(${AC},.6), 0 22px 54px rgba(0,0,0,.8); }
  .pin .i { width: 58px; height: 58px; border-radius: 16px; display: grid; place-items: center; background: var(--a); color: #101013; } .pin svg { width: 36px; height: 36px; }
  .pin b { display: block; font-size: 26px; letter-spacing: -.01em; } .pin small { display: block; margin-top: 3px; font-size: 18px; color: rgba(255,255,255,.66); }
  .foot { left: 84px; right: 84px; bottom: 40px; padding-top: 24px; border-top: 1.5px solid rgba(255,255,255,.13); display: flex; align-items: center; gap: 46px; z-index: 5; }
  .fact { display: flex; align-items: center; gap: 13px; } .fact svg { width: 34px; height: 34px; color: var(--a); } .fact b { display: block; font-size: 19px; } .fact small { display: block; margin-top: 2px; font-size: 16px; color: rgba(255,255,255,.64); }
  .url { margin-left: auto; font-size: 24px; font-weight: 750; }
  .end { inset: 0; display: flex; flex-direction: column; align-items: center; justify-content: center; text-align: center; z-index: 6; background: rgba(5,5,6,.0); }
  .end img { height: 120px; } .end h2 { margin-top: 40px; font: italic 900 96px/1 Saira; } .end h2 span { color: var(--a); display: block; }
  .end p { margin-top: 30px; font-size: 28px; color: rgba(255,255,255,.8); } .end .go { margin-top: 44px; padding: 18px 40px; border-radius: 10px; background: var(--a); color: #0b0b0b; font: italic 900 32px/1 Saira; transform: skewX(-10deg); }
  .dim { inset: 0; background: #050506; z-index: 5; }
`;
const html = `<!doctype html><meta charset="utf-8"><link href="https://fonts.googleapis.com/css2?family=Saira:ital,wght@1,900&display=swap" rel="stylesheet"><style>${css}</style>
<div class="shot">
  <div class="brand"><img src="${f('site/art/uplink-logo.webp')}"><i></i><span><b>Uplink</b><small>Private group chat and voice</small></span></div>
  <div class="rec" id="rec"><u></u>RECORD CALL</div>
  <div class="copy">${SCENES.map(([, , h, sub], i) => `<div class="scene" id="s${i}"><h1>${h.map((l) => `<span>${l}</span>`).join('')}</h1><p class="sub">${sub}</p></div>`).join('')}</div>
  <div class="scr"><div class="cam" id="cam">
    <img id="tl" src="${f('site/shots/record-timeline.webp')}"><div class="cover" id="cover"></div><div class="head" id="head"></div>
    <img id="mx" src="${f('site/shots/record-mixer.webp')}">
    <div class="ring" id="ringM" style="left:61px;top:1163px;width:70px;height:62px"></div>
    <div class="ring" id="ringS" style="left:1070px;top:439px;width:84px;height:72px"></div>
  </div></div>
  ${pin('p0', 'audio-lines', 'A track per voice', 'and one with everyone mixed', 'left:780px;top:690px')}
  ${pin('p1', 'volume-x', 'Kofi, muted', 'the other seven carry on', 'left:990px;top:690px')}
  ${pin('p2', 'sliders-horizontal', 'Sam Ortiz, −4.4 dB', 'sorry, Sam', 'left:780px;top:690px')}
  ${pin('p3', 'rotate-ccw-clock', 'Save mix', 'a new recording, beside the first', 'left:780px;top:690px')}
  <div class="foot" id="foot">${FACTS.map(([i, n, t]) => `<div class="fact">${ic(i)}<span><b>${n}</b><small>${t}</small></span></div>`).join('')}<span class="url">uplinkmessenger.com</span></div>
  <div class="dim" id="dim"></div>
  <div class="end" id="end"><img src="${f('site/art/uplink-logo.webp')}"><h2>Record the call.<span>Edit every voice.</span></h2><p>Record call is free in Uplink’s Marketplace.</p><div class="go">uplinkmessenger.com</div></div>
</div>
<script>
const SC = ${JSON.stringify(SCENES.map(([a, b]) => [a, b]))};
const cl = (x) => Math.max(0, Math.min(1, x)), ease = (x) => { x = cl(x); return x < .5 ? 4 * x * x * x : 1 - Math.pow(-2 * x + 2, 3) / 2; };
const ramp = (t, a, b) => ease((t - a) / (b - a)), lerp = (a, b, k) => a + (b - a) * k;
const $ = (id) => document.getElementById(id);
// The camera: [time, x, y, width of the source shown]; between keys it eases.
const KEYS = [[0, 0, 0, 1705], [1.2, 0, 0, 1705], [5.6, 855, 0, 1705], [6.6, 0, 460, 1080], [11, 0, 500, 1000],
  [11.6, 0, 0, 1705], [13, 0, 0, 1705], [16.2, 780, 160, 1080], [17.4, 640, 120, 1300], [21.6, 560, 80, 1400], [22.5, 300, 0, 1705]];
function camAt(t) {
  let i = 0; while (i < KEYS.length - 2 && t > KEYS[i + 1][0]) i++;
  const [ta, xa, ya, wa] = KEYS[i], [tb, xb, yb, wb] = KEYS[i + 1], k = ramp(t, ta, tb);
  return [lerp(xa, xb, k), lerp(ya, yb, k), lerp(wa, wb, k)];
}
window.R = (t) => {
  const [x, y, w] = camAt(t), s = 820 / w, hh = 600 / s;
  // A whole screen is 2560 wide and fits by width; centre it in the box's height then.
  const oy = hh > 1248 ? -(hh - 1248) / 2 : Math.min(y, 1248 - hh);
  $('cam').style.transform = 'scale(' + s + ') translate(' + (-x) + 'px,' + (-oy) + 'px)';
  // The waveforms grow up to the playhead while the call is recorded, then stay.
  const px = lerp(820, 2560, ramp(t, .6, 5.8));
  $('cover').style.left = px + 'px'; $('head').style.left = (px - 3) + 'px'; $('head').style.opacity = px < 2550 ? 1 : 0;
  $('mx').style.opacity = cl((t - 11.6) / .35);
  $('cover').style.opacity = $('head').style.opacity === '0' ? 1 : 1;
  SC.forEach(([a, b], i) => { const o = Math.min(cl((t - a) / .4), 1 - cl((t - b + .25) / .25)); const e = $('s' + i); e.style.opacity = o; e.style.transform = 'translateY(' + (1 - ease(o)) * 26 + 'px)'; });
  const pinAt = (id, a, b) => { const o = Math.min(cl((t - a) / .4), 1 - cl((t - b) / .3)); $(id).style.opacity = o; $(id).style.transform = 'translateY(' + (1 - ease(o)) * 20 + 'px)'; };
  pinAt('p0', 2.2, 5.8); pinAt('p1', 8, 11.2); pinAt('p2', 14.4, 16.7); pinAt('p3', 18.6, 21.6);
  const pulse = (a, b) => Math.min(cl((t - a) / .3), 1 - cl((t - b) / .3)) * (.75 + .25 * Math.sin(t * 7));
  $('ringM').style.opacity = pulse(7.4, 11.2); $('ringS').style.opacity = pulse(14, 16.8);
  $('rec').style.opacity = t < 22 ? .55 + .45 * (Math.sin(t * 5) > 0 ? 1 : 0) : 0;
  const end = cl((t - 22.2) / .7);
  $('dim').style.opacity = end * .96; $('end').style.opacity = cl((t - 22.6) / .6); $('end').style.transform = 'scale(' + (1.04 - .04 * ease(cl((t - 22.6) / .8))) + ')';
  $('foot').style.opacity = 1;
};
</script>`;

(async () => {
  const tmp = path.join(OUT, '.video.html'); fs.writeFileSync(tmp, html);
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1600, height: 900 }, deviceScaleFactor: 1.2 });
  await page.goto('file://' + tmp); await page.evaluate(() => document.fonts.ready);
  await page.waitForFunction(() => [...document.images].every((i) => i.complete && i.naturalWidth));
  const stills = (process.env.FRAMES || '').split(',').filter(Boolean).map(Number);
  if (stills.length) {
    for (const n of stills) { await page.evaluate((t) => R(t), n / FPS); await page.screenshot({ path: path.join(OUT, `still-${n}.png`) }); }
  } else {
    const mp4 = path.join(OUT, 'uplink-record-call.mp4');
    const ff = spawn('ffmpeg', ['-y', '-loglevel', 'error', '-f', 'image2pipe', '-framerate', String(FPS), '-i', '-',
      '-f', 'lavfi', '-i', 'anullsrc=r=48000:cl=stereo', '-shortest', '-c:v', 'libx264', '-preset', 'slow', '-crf', '17',
      '-pix_fmt', 'yuv420p', '-profile:v', 'high', '-movflags', '+faststart', '-c:a', 'aac', '-b:a', '128k', mp4], { stdio: ['pipe', 'inherit', 'inherit'] });
    for (let n = 0; n < FPS * LEN; n++) {
      await page.evaluate((t) => R(t), n / FPS);
      const buf = await page.screenshot({ type: 'png' });
      if (!ff.stdin.write(buf)) await new Promise((r) => ff.stdin.once('drain', r));
    }
    ff.stdin.end(); await new Promise((r) => ff.on('close', r));
    console.log('wrote', mp4);
  }
  await browser.close(); fs.unlinkSync(tmp);
})();
