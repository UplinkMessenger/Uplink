import {icon} from './concepts.mjs';

export const caverns=[
  {id:'shelf',title:'Crystal shelf',scene:'grotto',start:'files'},
  {id:'map',title:'Star map',scene:'cove',start:'captions'},
  {id:'album',title:'Field guide',scene:'grotto',start:'files'},
  {id:'station',title:'Echo’s workshop',scene:'cove',start:'rec'},
  {id:'panorama',title:'Panorama',scene:'grotto',start:'sync'},
];

// Only the surrounding copy and navigation change. The six animation
// scripts still run against the same screens and ordered steps as the site.
const features=[
  ['files','harbor','Share the full-size original.','Drop a video into your group’s shared folder, even if it’s several gigabytes. Uplink encrypts it on your device before it leaves.'],
  ['sync','harbor','Keep a folder up to date.','Choose a folder on your computer. New files go to Uplink, and changes from your other devices come back automatically.'],
  ['rec','studio','Give every voice a track.','Record a call with everyone’s permission. Each person gets a named track in one file, so you can edit one voice at a time.'],
  ['plugins','studio','Add just the tools you need.','Add translation, spam filtering or call recording from the Marketplace. Anyone can write a plugin. Each one is reviewed.'],
  ['sorting','signal','Keep distractions out.','Sort spam on your device, hide political texts and ask new contacts a quick question before they reach your inbox.'],
  ['captions','signal','Follow every speaker.','Read along as people talk. Each line names the speaker, and each device transcribes its own audio locally.'],
];

function extract(source,painted){
  const cards=[...source.matchAll(/<article [^>]*data-ft="([^"]+)">([\s\S]*?)<\/article>/g)];
  if(cards.length!==features.length)throw Error('The Uplink feature list has changed');
  return features.map(([key,image,tag,copy],index)=>{
    const html=cards.find(([,id])=>id===key)?.[2]||'';
    const title=html.match(/<span class="ft-title">([^<]*)<\/span>/)?.[1];
    const steps=html.match(/<div class="ft-meta">(.*?)<\/div>/)?.[1];
    const start=html.indexOf('<div class="gm ');
    if(!title||!steps||start<0||!html.includes('data-mock="ft-'+key+'"'))throw Error('Missing walkthrough for '+key);
    const screen=html.slice(start,html.lastIndexOf('</div>')).trim().replace('gm gm-fit ft-stage','gm gm-dark gm-fit ft-stage');
    const style=`--fx-x:${index%3*50}%;--fx-y:${Math.floor(index/3)*100}%`;
    return {key,title,steps,screen,tag,copy,style:painted?style+`;--art:url('/design/cave/${image}.webp');--half:${index%2*100}%`:style};
  });
}
const route=`<svg class="fx-route" viewBox="0 0 600 440" aria-hidden="true" preserveAspectRatio="none">
  <path d="M95 101Q189 8 299 63T505 111C624 200 432 203 488 307Q400 418 298 336C188 248 187 362 93 290Q20 177 95 101Z"/>
  <path d="M95 101Q241 254 488 307"/>
</svg>`;
const pictogram='<span class="fx-symbol" aria-hidden="true"></span>';
const painting='<span class="fx-picture" aria-hidden="true"></span>';
const next=(n)=>`<button type="button" data-skip="${n}" aria-label="${n===1?'Next':'Previous'} feature">${icon('arrow-left')}</button>`;
const controls=`<div class="ft-ctl" hidden>
  ${next(-1)}
  <button class="ft-play" type="button" aria-pressed="false" aria-label="Pause walkthroughs">
    <svg class="u-i i-pause" aria-hidden="true"><use href="#i-pause"/></svg>${icon('play')}
  </button>
  ${next(1)}
</div>`;

export function cavern(source,{id,scene,start},quiet=false){
  const album=id==='album',panorama=id==='panorama',station=id==='station',map=id==='map';
  const list=extract(source,album||panorama);
  const slides=list.map(({key,style,title,steps,copy,screen,tag})=>`
    <article class="ft-card${key===start?' is-open':''}" data-ft="${key}" style="${style}">
      <h3 class="ft-name">${panorama?painting:pictogram}<span>${title}</span>${station?icon('arrow-left'):''}</h3>
      <div class="ft-body" id="ft-${key}">
        <div class="fx-copy">
          <h4>${panorama?tag:title}</h4>
          <p>${copy}</p>
          <div class="ft-meta">${steps}</div>
          ${panorama?`<button type="button" class="fx-watch" aria-controls="fx-reel-${key}">${icon('play')}<span>Watch demo</span></button>`:''}
        </div>
        <div class="fx-reel" id="fx-reel-${key}">${screen}${panorama?painting:''}</div>
      </div>
    </article>`).join('');
  const player=`<div class="fx-player"><div class="ft-deck" data-ft-deck>${map?route:''}${slides}</div>${controls}</div>`;
  const gallery=album?`<div class="fx-gallery">${list.map(({key,title,style,tag})=>`
    <button type="button" data-open="${key}" aria-haspopup="dialog" style="${style}">
      ${painting}<span class="fx-caption"><strong>${title}</strong><span>${tag}</span>${icon('play')}</span>
    </button>`).join('')}</div>`:'';
  const scenery=quiet?'<div id="descent" aria-hidden="true"></div>':`<div class="fx-cave" aria-hidden="true">
      <div class="fx-depth"></div>
    </div>
    <div class="fx-floor" aria-hidden="true"></div>
    <div class="fx-roof" id="descent" aria-hidden="true"><img loading="lazy" decoding="async" src="/design/cave/descent.webp" alt="" width="2172" height="724"></div>`;
  return `<section id="features" aria-labelledby="fx-title" data-cave="${id}" data-scene="${quiet?'night':scene}">
    ${scenery}
    <div class="fx-inner">
      <div class="fx-intro">
        ${quiet?'':`<button class="fx-motion" type="button" aria-pressed="false" aria-label="Pause scene motion" title="Pause scene motion">
          <svg class="u-i" aria-hidden="true"><use href="#i-pause"/></svg>${icon('play')}
        </button>`}
        ${station?'<img src="/design/art/listen.webp" width="960" height="960" alt="">':''}
        <h2 id="fx-title">More than a <em>messenger.</em></h2>
        ${album?'<p>Pick a feature to see it in action.</p>':''}
      </div>
      ${gallery}
      ${album?`<dialog aria-label="Feature walkthroughs"><button class="fx-close" type="button" autofocus aria-label="Close">${icon('x')}</button>${player}</dialog>`:player}
    </div>
  </section>`;
}
