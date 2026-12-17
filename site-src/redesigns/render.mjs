import {islands} from "./islands.mjs";
import {concepts, icon, number} from './concepts.mjs';
import {demos, tour} from './previews.mjs';

export const pages = ['/', '/calls/', '/inbox/', '/desktop/', '/download/', '/partners/',
  '/relays/', '/security/', '/audit/', '/provenance/', '/provenance/audits/', '/provenance/contracts/'];

// Extract the original interactive components intact. Fail the build if their
// boundaries change instead of silently shipping a missing form or section.
function slice(html, from, to) {
  const start = html.indexOf(from);
  const end = html.indexOf(to, start + from.length);
  if(start < 0 || end < 0) throw new Error(`Missing section between ${from} and ${to}`);
  return html.slice(start,end);
}
const sky = {
  orbit:'archipelago', signal:'aurora', studio:'observatory', pocket:'coral', inbox:'crater',
  gravity:'outpost', workshop:'orbitals', contact:'garden', atlas:'crater',
};
const bat = {signal:'flight', studio:'listen', contact:'hello', workshop:'float'};
const mascot = pose => `<img class="rd-bat" src="/design/art/${pose}.webp" width="960" height="960" alt="">`;
const link = ([glyph, title, href]) => `<a class="rd-link" href="${href}">${icon(glyph)}${title}</a>`;

function landing(main, d) {
  const get = slice(main,'<div class="getit"','<a class="embed-link"');
  const embed = slice(main,'<a class="embed-link"','<p class="note">');
  const facts = slice(main,'<p class="note">','</p>')+'</p>';
  const version = slice(main,'<b id="now">','</b>')+'</b>';
  const stage = slice(main,'<div class="stage stage--chat"','\n  </div>\n</div>');
  const call = slice(main,'<div class="pv-tone"','<!-- The newsletter');
  const news = slice(main,'<div class="pv-tone " style="--ac:56,189,248"','<div class="pv-tone glow"');
  const features = slice(main,'<div class="pv-tone glow"','<div class="pv-tone " style="--ac:251,113,133"');
  const rest = main.slice(main.indexOf('<div class="pv-tone " style="--ac:251,113,133"'));
  if(!rest.includes('id="monad"')) throw new Error('Missing end of page');
  const {id,tag,heading,lead,action,first}=d;
  const art = id === 'orbit' ? islands() : sky[id] ? `<img fetchpriority="high" class="rd-sky" src="/design/art/${sky[id]}.webp" alt="">` : '';
  const live = `<section class="rd-live" id="live"><div class="rd-width">
    <div><span class="rd-eyebrow">Public space · Alpha Testers</span><h2>Meet the people<br>trying <em>Uplink.</em></h2>
    <p>Pick a name and say hello. Messages in this public chat appear here and in the app.</p>${embed}</div>
    ${stage}</div></section>`;
  const hero = `<section class="hero rd-hero" id="top" data-enter>
    ${art}
    <div class="rd-width rd-content">
      <div class="rd-copy">
        <div class="rd-eyebrow"><span>${version}</span>${tag}</div>
        <h1>${heading}</h1>
        <div class="rd-summary">
          <p>${lead}</p>
          <div class="rd-actions">${get} ${link(action)}</div>
          ${id==='contact'?embed: ['signal','orbit','cinema','studio','atlas','workshop'].includes(id)?'':facts}
        </div>
      </div>
      ${bat[id]?mascot(bat[id]):''}
      <div class="rd-demo" data-enter-media ${id==='contact'?'id="live"':''}>${id==='contact'?stage:demos[id]()}</div>
    </div></section>`;
  const inside = `<section class="rd-tour" id="inside"><div class="rd-width">
    <div class="rd-tour-head"><div><span class="rd-eyebrow">App tour</span><h2>Inside <em>Uplink.</em></h2></div>
    <p>Explore the app one screen at a time.</p></div>${tour(first)}</div></section>`;
  const wrap = `<section class="rd-end" data-moment="letters-assemble" data-moment-opts='{"spread":0.45}'>
    <div class="rd-width"><h2 class="mo-la__type">Bring your crew.</h2>
    <p>Free on Android, Mac, Windows, Linux and the web.</p>
    <div class="rd-actions">${get} ${link(['globe','All platforms','/download/'])}</div>${facts}</div></section>`;
  const parts = {hero,live,inside,features,news,call,rest,wrap};
  const order = {
    studio:'hero call inside news features live',
    contact:'hero call news inside features',
    atlas:'hero features live call news',
    cinema:'hero call inside live news features',
    workshop:'hero features inside news live call',
    gravity:'hero call live news inside features',
    pocket:'hero live inside call news features',
    orbit:'hero inside live call news features',
    inbox:'hero inside features news live call',
    signal:'hero live call news inside features',
  };
  return (order[id]+' rest wrap').split(' ').map(key=>parts[key]).join('\n');
}

function switcher(d, path){
  const i = concepts.indexOf(d);
  const prev = concepts.at(i - 1), next = concepts[(i+1)%concepts.length];
  return `<nav class="rd-switch" aria-label="Compare designs">
    <a href="/ideas/#${d.id}" aria-label="All designs" title="All designs">${icon('layout-grid')}</a>
    <a href="/ideas/${prev.id}${path}" aria-label="Previous design" title="${prev.title}">${icon('arrow-left')}</a>
    <span>${number(i)}<b>${d.title}</b></span>
    <a href="/ideas/${next.id}${path}" aria-label="Next design" title="${next.title}">${icon('arrow-left')}</a>
    <button type="button" aria-label="Collapse design controls" aria-expanded="true">${icon('x')}${icon('layout-grid')}</button>
  </nav>`;
}

export function render(html, d, path, review, motion) {
  const home = path === '/';
  const prefix = review ? '/ideas/'+d.id : '';
  const tick = slice(html,'<nav class="pv-tick"', '</header>');
  const inside = d.id === 'atlas' ? '#top' : '#inside';
  const jump = `<a class="rd-jump" href="/${inside}">App tour</a>`;
  const more = `<a href="/#live">Live chat</a><a href="/#call">Try a call</a><a href="/#features">Feature demos</a>`;
  if(home) {
    const main = slice(html, '<main>', '</main>');
    html = html.replace(main,()=>`<main>\n${landing(main,d)}\n`);
  }
  html = html.replace('<html lang="en">',`<html lang="en" data-type="software" data-motion data-design="${d.id}" style="--light-accent:${d.ink};--accent:${d.tone}">`)
    .replace('</head>\n<script src="/pages.js','<script src="/pages.js')
    .replace(/<link [^>]+href="https:\/\/fonts\.[^>]*>\n/g,'')
    .replace('</head>',`<meta name="page-type" content="software"><meta name="site-kind" content="software">
      ${review?'<meta name="robots" content="noindex,nofollow">':''}
      ${home&&motion?`<script>document.documentElement.classList.add('m-enter');setTimeout(()=>document.documentElement.classList.add('m-enter-done'),700)</script>
      <link rel="stylesheet" href="/design/motion/motion.css">
      <script type="module" src="/design/motion/motion.js"></script>
      <script type="module" src="/design/moments/moments.js"></script>`:''}
      <link rel="stylesheet" href="/design/design.css">
      <script type="module" src="/design/design.js"></script></head>`)
    .replace(/<body [^>]*>/, '$&<a class="rd-skip" href="#content">Skip to content</a>')
    .replace('<main>', '<main id="content">')
    .replace(tick,'').replace('<footer class="pv-foot">',tick+'<footer class="pv-foot">')
    .replace('aria-label="Sections">', 'aria-label="Sections">'+jump)
    .replace(/<div class="pv-mega-p">/, '$&'+more)
    .replace(/id="pv-drawer" hidden><div class="u-wrap">/, '$&'+jump+more)
    .replace('<span>Get Uplink</span>',`<span>${icon('download')} Get Uplink</span>`)
    .replace(/href="\/(#[\w-]+)"/g,home?'href="$1"':'href="/$1"');
  if(review) {
    html = html.replace(/(<a\b[^>]*? href=")(\/[^"#?]*)(?=[#"?])/g, (_,part,url) =>
      part + (pages.includes(url) ? prefix+url : /^\/(app\/|uplink[.-])/.test(url)?'https://uplinkmessenger.com'+url:url));
    html = html.replace('</body>',switcher(d,path)+'</body>');
  }
  return html;
}

