import {islands} from "./islands.mjs";
import {concepts, icon, number} from './concepts.mjs';
import {demos, tour} from './previews.mjs';
import {chatAutofill,frameMarkup,frameNav,projection} from './orbit.mjs';
import {introCopy,orbitIntro} from './intro.mjs';
import {appTour,tours} from './tours.mjs';
import {orbitLetter,newsletter} from './letters.mjs';
import {caverns,cavern} from './cavern.mjs';
import {underground} from './core.mjs';

export const pages = ['/', '/calls/', '/inbox/', '/desktop/', '/plugins/', '/download/', '/partners/',
  '/relays/', '/security/', '/audit/', '/provenance/', '/provenance/audits/', '/provenance/contracts/'];

// Extract the original interactive components intact. Fail the build if their
// boundaries change instead of silently shipping a missing form or section.
function slice(html, from, to) {
  const start = html.indexOf(from);
  const end = html.indexOf(to, start + from.length);
  if(start < 0 || end < 0) throw new Error(`Missing section between ${from} and ${to}`);
  return html.slice(start,end);
}
const newsStart = '<div class="pv-tone " style="--ac:56,189,248"';

export function callControls(html) {
  return slice(html, '<div class="pv-tone" style="--ac:74,222,128"><section id="call"', newsStart);
}

const sky = {
  orbit:'archipelago', signal:'aurora', studio:'observatory', pocket:'coral', inbox:'crater',
  gravity:'outpost', workshop:'orbitals', contact:'garden', atlas:'crater',
};
const bat = {signal:'flight', studio:'listen', contact:'hello', workshop:'float'};
const mascot = pose => `<img class="rd-bat" src="/design/art/${pose}.webp" width="960" height="960" alt="">`;
const link = ([glyph, title, href]) => `<a class="rd-link" href="${href}">${icon(glyph)}${title}</a>`;

function landing(main, d, frame, controls) {
  const get = slice(main,'<div class="getit"','<a class="embed-link"');
  const embed = slice(main,'<a class="embed-link"','<p class="note">');
  const facts = slice(main,'<p class="note">','</p>')+'</p>';
  const version = slice(main,'<b id="now">','</b>')+'</b>';
  const stage = slice(main,'<div class="stage stage--chat"','\n  </div>\n</div>');
  const call = callControls(main);
  const news = slice(main,newsStart,'<div class="pv-tone glow"');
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
    <div class="wrap rd-width rd-content">
      ${d.introDesign?introCopy(d.introDesign,version,get):`<div class="rd-copy">
        <div class="rd-eyebrow"><span>${version}</span>${tag}</div>
        <h1>${heading}</h1>
        <div class="rd-summary">
          <p>${lead}</p>
          <div class="rd-actions">${get} ${link(action)}</div>
          ${id==='contact'?embed: ['signal','orbit','cinema','studio','atlas','workshop'].includes(id)?'':facts}
        </div>
      </div>`}
      ${bat[id]?mascot(bat[id]):''}
      ${frame?frameMarkup(frame):`<div class="rd-demo" data-enter-media ${id==='contact'?'id="live"':''}>${id==='contact'?stage:id==='orbit'?'':demos[id]()}</div>`}
    </div>${frame?projection(frame):''}${frame&&controls?frameNav(frame):''}</section>`;
  const inside = d.tourDesign ? appTour(d.tourDesign,d.quiet) : `<section class="rd-tour" id="inside"><div class="rd-width">
    <div class="rd-tour-head"><div><span class="rd-eyebrow">App tour</span><h2>Inside <em>Uplink.</em></h2></div>
    <p>Explore the app one screen at a time.</p></div>${tour(first)}</div></section>`;
  const wrap = `<section class="rd-end" data-moment="letters-assemble" data-moment-opts='{"spread":0.45}'>
    <div class="rd-width"><h2 class="mo-la__type">Bring your crew.</h2>
    <p>Free on Android, Mac, Windows, Linux and the web.</p>
    <div class="rd-actions">${get} ${link(['globe','All platforms','/download/'])}</div>${facts}</div></section>`;
  const parts = {hero,live,inside,features,news:d.letterDesign?newsletter(news,d.letterDesign):news,call,rest,wrap};
  if(d.caveDesign){
    // The island composer owns the single moderated room. Keep the SDK's
    // backing form and list without the old phone or a second public panel.
    const engine=slice(stage,'<div class="hc" id="hero-chat"','</uplink-chat>')+'</uplink-chat>';
    const header=hero.replace('href="#live"','href="#sky-chat"')
      .replace('</section>',()=>'<div hidden inert data-nosnippet>'+engine+'</div></section>');
    const ending=underground(get,link(['globe','All platforms','/download/']),facts,d.quiet);
    return ['<div class="orbit-world">',header,parts.news,inside,cavern(features,d.caveDesign,d.quiet),ending,'</div>'].join('\n');
  }
  const order = {
    studio:'hero call inside news features live',
    contact:'hero call news inside features',
    atlas:'hero features live call news',
    cinema:'hero call inside live news features',
    workshop:'hero features inside news live call',
    gravity:'hero call live news inside features',
    pocket:'hero live inside call news features',
    orbit:d.letterDesign?'hero news inside features live call':'hero inside live call news features',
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

export function render(html, d, path, review, motion, frame) {
  const home = path === '/';
  const publish = review==='publish';
  const preview = publish || review==='preview';
  const orbitPreview = preview && d.id==='orbit';
  const tourTitle=d.tourDesign?.title;
  const caveTitle=d.caveDesign?.title;
  if(orbitPreview && home) d={introDesign:orbitIntro,tourDesign:tours[0],letterDesign:orbitLetter,caveDesign:caverns[0],...d};
  const prefix = preview ? (d.quiet?'/preview/quiet':'/preview') : review ? '/ideas/'+d.id : '';
  const tick = slice(html,'<nav class="pv-tick"', '</header>');
  const inside = d.id === 'atlas' ? '#top' : '#inside';
  const jump = `<a class="rd-jump" href="/${inside}">App tour</a>`;
  const callPath = publish ? '/calls/#call' : orbitPreview ? 'https://uplinkmessenger.com/#call' : '/#call';
  const more = `<a href="/#${orbitPreview?'sky-chat':'live'}">Live chat</a><a href="${callPath}">Try a call</a><a href="/#features">Feature demos</a><a href="/plugins/">Plugins</a>`
    + (orbitPreview?'<a href="/#sdk">Chat SDK</a>':'');
  if(home) {
    const main = slice(html, '<main>', '</main>');
    html = html.replace(main,()=>`<main>\n${landing(main,d,frame,!preview)}\n`);
  }
  if(orbitPreview && path==='/provenance/'){
    html=html.replace(' More coverage is under <a href="/#press">What they\'re saying</a>.','');
  }
  html = html.replace('<html lang="en">',`<html lang="en" data-type="software" data-motion data-design="${d.id}" style="--light-accent:${d.ink};--accent:${d.tone}">`)
    .replace('</head>\n<script src="/pages.js','<script src="/pages.js')
    .replace(/<link [^>]+href="https:\/\/fonts\.[^>]*>\n/g,'')
    .replace('</head>',`<meta name="page-type" content="software"><meta name="site-kind" content="software">
      ${review&&!publish?'<meta name="robots" content="noindex,nofollow">':''}
      ${home&&motion?`<script>document.documentElement.classList.add('m-enter');setTimeout(()=>document.documentElement.classList.add('m-enter-done'),700)</script>
      <link rel="stylesheet" href="/design/motion/motion.css">
      <script type="module" src="/design/motion/motion.js"></script>
      ${publish?'':'<script type="module" src="/design/moments/moments.js"></script>'}`:''}
      <link rel="stylesheet" href="/design/design.css">
      ${orbitPreview?'<link rel="stylesheet" href="/design/orbit-nav.css">':''}
      <script type="module" src="/design/design.js"></script></head>`)
    .replace(/<body [^>]*>/, '$&<a class="rd-skip" href="#content">Skip to content</a>')
    .replace('<main>', '<main id="content">')
    .replace(tick,'')
    .replace('aria-label="Sections">', 'aria-label="Sections">'+jump)
    .replace(/<div class="pv-mega-p">/, '$&'+more)
    .replace(/id="pv-drawer" hidden><div class="u-wrap">/, '$&'+jump+more)
    .replace(/<div><b>Uplink<\/b>(?!<a href="\/plugins\/")/, '$&<a href="/plugins/">Plugins</a>')
    .replace('<span>Get Uplink</span>',`<span>${icon('download')} Get Uplink</span>`)
    .replace(/href="\/(#[\w-]+)"/g,home?'href="$1"':'href="/$1"');
  if(!d.quiet) {
    html = orbitPreview
      ? html.replace('</header>', '$&\n'+tick)
      : html.replace('<footer class="pv-foot">', tick+'$&');
  }
  if(review&&!publish) {
    html = html.replace(/(<a\b[^>]*? href=")(\/[^"#?]*)(?=[#"?])/g, (_,part,url) =>
      part + (pages.includes(url) ? prefix+url : /^\/(app\/|uplink[.-])/.test(url)?'https://uplinkmessenger.com'+url:url));
    if(!preview&&!frame)html = html.replace('</body>',switcher(d,path)+'</body>');
  }
  if(home&&d.id==='orbit')html=html
      .replace('id="hc-name"',`id="hc-name" ${chatAutofill}`)
      .replace('id="hc-input"',`id="hc-input" ${chatAutofill}`);
  if(frame){
    if(!preview)html=html.replace(/<title>.*?<\/title>/,`<title>${frame.number} · ${frame.title} | Uplink Orbit</title>`);
    html=html.replace('<html lang="en"',`<html lang="en" data-frame="${frame.id}"`)
      .replace('src="/hero-chat.js"','src="/design/header-chat.js"')
      .replace('</head>',`<link rel="stylesheet" href="/design/orbit.css">
      ${frame.id==='ribbon'?'<link rel="stylesheet" href="/design/bars.css">':''}
      ${frame.id==='ribbon'&&!preview?'<script type="module" src="/design/bars.js"></script>':''}
      <script type="module" src="/design/orbit.js"></script></head>`);
  }
  if(d.introDesign&&!publish)html=html.replace(/<title>.*?<\/title>/,`<title>${d.introDesign.title} | Uplink</title>`);
  if(d.introDesign)html=html
    .replace('</head>',`<link rel="stylesheet" href="/design/intro.css">
    <script type="module" src="/design/intro.js"></script></head>`);
  if(tourTitle)html=html.replace(/<title>.*?<\/title>/,`<title>${tourTitle} · Uplink app tour</title>`);
  if(d.tourDesign)html=html.replace('</head>',`<link rel="stylesheet" href="/design/tour.css">
    <link rel="stylesheet" href="/design/letters.css">
    <script type="module" src="/design/tour.js"></script></head>`);
  if(caveTitle)html=html.replace(/<title>.*?<\/title>/,`<title>${caveTitle} · Uplink features</title>`);
  if(d.caveDesign)html=html
    // These mockups belonged to the previous homepage. The six feature
    // walkthroughs still use mock.js, mock.css and features.js.
    .replace('<head>',`<head>
    <link rel="preload" href="/design/InterVariable-latin.woff2" as="font" type="font/woff2" crossorigin>
    <link rel="preload" href="/design/Saira-BlackItalic.woff2" as="font" type="font/woff2" crossorigin>`)
    .replace(/<link rel="stylesheet" href="\/mock\/(?:hero|hero3d|h3-plugins|h3-space|calls3d|pair3d|community3d|inbox|blends)\.css">/g,'')
    .replace(/<script src="\/mock\/(?:hero|inbox|blends)\.js" defer><\/script>/g,'')
    .replace('</head>',`<script>
      // Keep native markup as the fallback when scripting is unavailable.
      // Arm this before layout so artwork is requested only as it approaches.
      if ('IntersectionObserver' in window) {
        const near = new IntersectionObserver(entries => {
          for (const entry of entries) if (entry.isIntersecting) {
            entry.target.classList.add('art-ready');
            near.unobserve(entry.target);
          }
        }, {rootMargin:'440px 0px'});
        document.addEventListener('DOMContentLoaded', () => {
          for (const area of document.querySelectorAll('.gt-stage, .fx-roof, [data-cave], .fx-floor, .deep-scene')) near.observe(area);
        }, {once:true});
        document.documentElement.classList.add('defer-art');
      }
    </script></head>`)
    .replace('<script type="module" src="/call.js"></script>','')
    .replace("if (!light || params.has('h3') || params.has('h3plain'))", "if (document.getElementById('h3') && (!light || params.has('h3') || params.has('h3plain')))")
    .replace('href="/mock/features.css"','href="/design/cave-stages.css"')
    .replace('</head>',`<link rel="stylesheet" href="/design/orbit-preset.css">
    <link rel="stylesheet" href="/design/cavern.css">
    <link rel="stylesheet" href="/design/core.css">
    <script type="module" src="/design/core.js"></script>
    <script type="module" src="/design/cavern.js"></script></head>`);
  if(home&&d.quiet)html=html.replace('</head>','<link rel="stylesheet" href="/design/quiet.css"></head>');
  return html;
}
