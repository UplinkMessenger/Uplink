import {icon,screens} from './concepts.mjs';

export const tours=[
  {id:'window',title:'Side by side',start:'spaces'},
  {id:'pocket',title:'Pocket',start:'voice'},
  {id:'glance',title:'Spotlight',start:'messages'},
];

const scenes=[
  ['messages','Messages','message-circle','One <em>inbox.</em>','Find a chat across your connected accounts and pick up where you left off.'],
  ['spaces','Spaces','users','Find your <em>crew.</em>','Give each project its own room. See replies, shared files and who’s around.'],
  ['voice','Voice','headphones','Drop into <em>voice.</em>','Join friends in a voice room and keep the conversation going in chat.'],
  ['files','Files','folder','Shared <em>files.</em>','Keep the original artwork, briefs and notes together in a shared folder.'],
];

function guides(){
  return `<details class="gt-guides"><summary>${icon('book-open')} App guides ${icon('chevron-down')}</summary><div>
    ${Object.values(screens).map(([glyph,label,,,,doc])=>`<a href="/docs/${doc}/">${icon(glyph)}${label}</a>`).join('')}
    <a href="/docs/files/">${icon('folder')}Shared files</a>
  </div></details>`;
}

const source=(kind,key)=>`/design/inside/${kind}-${key}.webp`;

function device(kind,start){
  const shell=kind==='desktop'
    ? '<img class="gt-case" alt="" width="1448" height="1086" loading="lazy" src="/design/art/star-laptop.webp">'
    : `<span class="gt-case" aria-hidden="true" style="border-image-source:url('/design/art/pocket-shell.webp')"></span>
       <img class="gt-charm" alt="" loading="lazy" width="192" height="195" src="/design/art/orbit-charm.webp">`;
  const name=scenes.find(([key])=>key===start)[1];
  return `<a class="gt-device gt-${kind}" data-device="${kind}" href="${source(kind,start)}" aria-label="Enlarge ${name} on ${kind}">
    ${shell}
    <img class="gt-display" loading="lazy" src="${source(kind,start)}" alt="Uplink ${name} on ${kind}">
  </a>`;
}

const step=n=>`<button type="button" class="gt-step" data-step="${n}" aria-label="${n===1?'Next':'Previous'} feature">${icon('arrow-left')}</button>`;
const devices=`<div class="gt-formats" role="group" aria-label="Device">
  <button type="button" data-format="desktop" aria-label="Desktop" title="Desktop">${icon('laptop')}</button>
  <button type="button" data-format="phone" aria-label="Phone" title="Phone">${icon('smartphone')}</button>
</div>`;
const enlarge=`<svg aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-width="1.8"><path d="M4 9V4h5m6 0h5v5m0 6v5h-5M9 20H4v-5"/></svg>`;

// Each glint is anchored to a facet of the painted valley. The last point
// is the communications tower across the lake.
const valley=`<div class="gt-valley" aria-hidden="true">
  <div class="gt-crystals">
    ${[[7.55,14.7],[4.1,35.4],[10.3,52],[13.3,68],[99.15,29.2],[95.5,49.3],[93.7,57.4],[88.7,75.3]]
       .map(([x,y],i)=>`<i style="left:${x}%;top:${y}%;animation-delay:-${(i*53%120)/10}s"></i>`).join('')}
    <b></b>
  </div>
</div>`;

export function appTour({id,start},quiet=false){
  const heading=`<h2>Inside <em>Uplink.</em></h2>`;
  const controls=`<div class="gt-choices" role="group" aria-label="App features">
    ${scenes.map(([key,label,glyph])=>`<button type="button" data-view-choice="${key}" aria-pressed="${key===start}" aria-label="${label}">${icon(glyph)}<span>${label}</span></button>`).join('')}
  </div>`;
  const copy=`<div class="gt-copy" aria-live="polite">${scenes.map(([key,,,headline,text])=>`<div data-caption ${key===start?'':'hidden'}>
    <h2>${headline}</h2><p>${text}</p></div>`).join('')}</div>`;
  const stage=`<div class="gt-stage">${device('desktop',start)}${device('phone',start)}</div>`;
  const foot=`<div class="gt-foot">${devices}<button type="button" data-enlarge>${enlarge} Enlarge</button>${guides()}
    <button class="gt-motion" type="button" aria-label="Pause scene motion" title="Pause scene motion" aria-pressed="false">
      <svg aria-hidden="true" viewBox="0 0 20 20"><path d="M6 3v14M14 3v14" stroke="currentColor" stroke-width="2.5"/></svg>${icon('play')}
    </button></div>`;
  const viewer=`<dialog class="gt-zoom" aria-label="App screenshots">
    <div class="gt-zoom-nav">
      ${devices}<strong aria-live="polite"></strong>
      <a aria-label="Open original image" title="Open original image" target="_blank" rel="noopener">${icon('square-arrow-out-up-right')}</a>
      <button type="button" data-close autofocus aria-label="Close">${icon('x')}</button>
    </div>
    <div class="gt-enlarged"><img alt=""></div>
    <div class="gt-travel">${step(-1)}<span></span>${step(1)}</div>
  </dialog>`;
  let content;
  if(id==='window'){
    content=`<div class="gt-heading">${heading} ${controls}</div>${stage} ${foot}`;
  }else if(id==='pocket'){
    content=`<div class="gt-panel">${copy} ${controls} ${foot}</div>${stage}`;
  }else{
    content=`<div class="gt-heading">${heading} ${devices}</div>${stage}
      <div class="gt-carousel">${step(-1)}${controls}${step(1)}</div>${foot}`;
  }
  return `<section class="rd-tour" id="inside" data-tour="${id}" data-format="${id==='pocket'?'phone':'desktop'}" aria-label="App tour">
    ${quiet?'<div class="gt-night" aria-hidden="true"></div>':valley}
    <div class="rd-width">${content}</div>${viewer}
  </section>`;
}
