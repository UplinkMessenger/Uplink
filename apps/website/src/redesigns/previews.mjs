import {readFileSync} from 'node:fs';
import {icon, face, faces, sticker, screens, number} from './concepts.mjs';

const choice = (value, label, active) =>
  `<button type="button" data-choice="${value}" aria-pressed="${active}">${label}</button>`;
const panel = (value, content, active) => `<div data-pane="${value}" ${active ? '' : 'hidden'}>${content}</div>`;
const preview = (label, glyph) => `<span class="rd-sample">${icon(glyph)}${label}</span>`;
const label = (name, text) => `<div class="rd-post">${face(name)}<div>${text}</div></div>`;

function desktop() {
  const spaces = [
    ['general','hash','General', label(0, `<b>Maya Chen</b><small>7:14 PM</small><p>Just finished the artwork for movie night!</p>
      <img src="/design/art/archipelago.webp" class="rd-attachment" alt="A radio link between floating islands under a ringed planet">`)
      +label(6, `<b>Jo Park</b><small>7:16 PM</small><p>That’s the one. See you at eight?</p>`)],
    ['lounge','headphones','Voice lounge',`<div class="rd-lounge">${faces()}<h3>Movie night</h3>Three friends in voice<a href="#call">Try a browser call ${icon('chevron-right')}</a></div>`],
    ['files','folder','Shared files',`<div class="rd-files">${[['archipelago','Movie poster'],['garden','Moon base'],['aurora','First flight']].map(([key,name])=>`<a href="/design/art/${key}.webp" target="_blank" rel="noopener"><img src="/design/art/${key}.webp" alt="">${name} ${icon('square-arrow-out-up-right')}</a>`).join('')}<a href="/docs/files/">Explore Files spaces ${icon('chevron-right')}</a></div>`],
  ];
  return `<div class="rd-window rd-desk app-frame" data-switch="desktop">
    <div class="rd-desktop-bar"><i></i><i></i><i></i><span>Uplink</span>${preview('Preview','app-window')}</div>
    <div class="rd-desk-body">
      <div class="rd-rail" aria-hidden="true"><img src="/art/uplink-logo.webp" alt=""><img src="/design/art/garden.webp" alt="">${face(4)}${face(5)}</div>
      <div class="rd-spaces"><b>Night Owls</b><small>Spaces</small>${spaces.map(([key,glyph,title],i)=>choice(key,icon(glyph)+title,!i)).join('')}</div>
      <div class="rd-thread">${spaces.map(([key,glyph,title,body],i)=>panel(key,`<div class="rd-line">${icon(glyph)} <b>${title}</b>${faces()}</div>${body}`,!i)).join('')}</div>
      <div class="rd-people"><small>Online — 4</small>${[['Maya Chen',0],['Jo Park',6],['Sam Ortiz',4],['Lena Ray',2]].map(([name,n])=>`<div>${face(n)}${name}</div>`).join('')}</div>
    </div></div>`;
}

function signal(){
  return `<nav class="rd-signal" aria-label="Explore Uplink">${[
    ['message-circle','Public chat','Send a message','#live'],
    ['mic','Voice & video','Try a browser call','#call'],
    ['folder','Shared files','See how it works','#features'],
    ['puzzle','Plugins','Browse tools','/docs/plugins/'],
  ].map(([glyph,title,sub,href])=>`<a href="${href}">${icon(glyph)}<span><b>${title}</b>${sub}</span>${icon('chevron-right')}</a>`).join('')}</nav>`;
}

// These are the application's mono, 22.05 kHz PCM16 clips. Show their real peak levels.
function waveform(sound, start) {
  const wav = readFileSync(new URL(`../../../../assets/soundboard/${sound}.wav`, import.meta.url));
  const data = wav.subarray(wav.indexOf('data') + 8);
  const dt = 5.5 / 120;
  const peaks = Array.from({length:120},(_,i)=>{
    let peak = 0;
    const offset = Math.round((i * dt - start) * 22050);
    for (let j = Math.max(0,offset); j < offset + dt * 22050 && j*2 < data.length; j++)
      peak = Math.max(peak, Math.abs(data.readInt16LE(j*2)));
    return peak;
  });
  const max = Math.max(...peaks);
  return `<svg viewBox="0 0 360 64" preserveAspectRatio="none" aria-hidden="true">${peaks.map((p,i)=>{
    const h = Math.max(1,Math.sqrt(p/max)*30);
    return `<path d="M${i*3+1} ${32-h}v${2*h}" />`;
  }).join('')}</svg>`;
}
function mixer(){
  return `<div class="rd-window rd-mix"><div class="rd-line">${icon('sliders-horizontal')} <b>Track mixer</b>${preview('Soundboard demo','audio-lines')}</div>
    <div class="rd-mix-body">${[['drumroll','Drumroll',0,'#73e5b6'],['tada','Ta-da',2.3,'#91c4ff'],['applause','Applause',2.7,'#ffc173']].map(([id,title,start,color])=>
      `<div class="rd-track" style="--track:${color}" data-start="${start}" data-sound="${id}">
        <label>${title}<input aria-label="${title} volume" type="range" min="0" max="100" value="55"></label>
        <div class="rd-wave">${waveform(id,start)}</div>
        <button type="button" aria-label="Mute ${title}" aria-pressed="false">${icon('volume-2')}${icon('volume-x')}</button>
      </div>`).join('')}</div>
    <div class="rd-transport"><button type="button" data-play>${icon('play')}<span>Play mix</span></button><output>0.0 / 5.5 s</output><a href="/docs/record-call/">Recording guide ${icon('chevron-right')}</a></div>
    <div role="status"></div></div>`;
}

function pocket(){
  const pack = [['03','Flying'],['04','Heart eyes'],['06','Laughing'],['18','Music'],['24','Curious']];
  return `<div class="rd-pocket"><div class="rd-window rd-chat">
    <div class="rd-line">${face(0)}<b>Maya Chen</b>${preview('Preview','lock')}</div>
    <div class="rd-bubbles"><span>Free for movie night?</span><span>Count me in!</span><span>See you at 8</span>
    <div aria-live="polite" class="rd-sent">${sticker('03','Flying')}</div></div>
    <p>Try a sticker</p><div class="rd-pack">${pack.map(([id,alt],i)=>`<button type="button" aria-label="${alt}" aria-pressed="${!i}">${sticker(id,alt)}</button>`).join('')}</div>
  </div></div>`;
}

function inbox(){
  const messages = [
    [0,'Maya Chen','Uplink','Can you send the poster?','I’m putting together the invite for Friday.','7:14 PM'],
    [4,'Sam Ortiz','Telegram','Saved you a seat!','We’re right up front, near the stage.','6:40 PM'],
    [6,'Jo Park','Discord','Voice chat after dinner?','Bring the new playlist.','5:30 PM'],
    [2,'Lena Ray','Slack','The final cut is ready.','I put it in our shared folder.','3:15 PM'],
    [3,'Noah Grey','Uplink','Thanks for the invite.','I’ll bring popcorn.','2:48 PM'],
  ];
  return `<div class="rd-window rd-inbox"><div class="rd-line">${icon('message-circle')}<b>Messages</b>${preview('Sample inbox','app-window')}</div>
    <div class="rd-networks">${['All','Uplink','Telegram','Discord','Slack'].map((n,i)=>`<button type="button" aria-pressed="${!i}" data-network="${n}">${n}</button>`).join('')}</div>
    <div class="rd-rows">${messages.map(([n,who,network,msg,extra,time])=>`<details data-service="${network}">
      <summary>${face(n)}<span><b>${who}</b><small>${msg}</small></span><span class="rd-origin">${time}<small>${network}</small></span></summary><p>${extra}</p></details>`).join('')}</div>
    <a href="/docs/networks/">See supported networks ${icon('chevron-right')}</a></div>`;
}

function cinema(){
  return `<div class="rd-film">
    <div class="rd-film-stage"><img src="/design/art/garden.webp" alt="A relay on an island above the clouds">
      <div class="rd-film-head">${preview('Watch together · Preview','film')}${faces()}</div>
      <button type="button" aria-label="Play slideshow" data-play>${icon('play')}${icon('circle-stop')}</button>
      <div class="rd-scrubber"><b>Moon Relay</b><input type="range" min="0" max="15" value="0" step="0.1" aria-label="Slideshow time in seconds"><output>0:00 / 0:15</output></div>
    </div></div>`;
}

function floor(){
  return `<div class="rd-floor">
    <div class="rd-map" role="group" tabindex="0" aria-label="Spatial call preview. Tap or use arrow keys to move.">
      <div class="rd-ring"></div>
      ${[[0,'Maya',27,31],[6,'Jo',19,58],[5,'Lena',78,28],[4,'Sam',80,71]].map(([n,who,x,y])=>`<span class="rd-friend" style="left:${x}%;top:${y}%" data-person="${who}">${face(n)}<b>${who}</b></span>`).join('')}
      <span class="rd-self">${sticker('01')}<b>You</b></span>
    </div><div class="rd-listening">${icon('headphones')}<output aria-live="polite"></output></div>
    <span>Tap to move or use the arrow keys</span></div>`;
}

const plugins = [
  ['soundboard','Soundboard','audio-lines','Play a sound for everyone on a call. Try one here on your device.',
    `<div class="rd-pads">${['applause','boing','ding'].map(n=>`<button type="button" data-pad="${n}" aria-pressed="false">${icon('play')}${n}</button>`).join('')}</div><div role="status"></div>`],
  ['live-captions','Live captions','type','Follow a conversation as each person speaks. Captions across devices are in alpha.',label(0,'<b>Maya</b><p>Can you hear the music?</p>')],
  ['watch-together','Watch together','film','Play a video from a Files space for friends on the call. Everyone sees the same moment.','<img class="rd-plugin-img" src="/design/art/archipelago.webp" alt="A ringed planet over islands">'],
  ['scribe','Scribe','file-text','Turn a recorded call into a transcript with a name and time beside each line.',label(6,'<b>Jo · 0:12</b><p>Doors open at eight.</p>')],
  ['spotify','Spotify','music','Let everyone in your circle’s call add music to one shared queue.',label(4,'<b>Sam added a track</b><p>1 song in the queue</p>')],
];
function workshop(){
  return `<div class="rd-workshop" data-switch="plugins">
    <div class="rd-tiles">${plugins.map(([id,title,glyph],i)=>choice(id,icon(glyph)+title,!i)).join('')}</div>
    <div class="rd-tool rd-window">${plugins.map(([id,title,glyph,desc,detail],i)=>panel(id,`<div><h3>${title}</h3><p>${desc}</p><a href="/docs/${id}/">Read the guide ${icon('chevron-right')}</a></div><div class="rd-tool-preview">${detail}</div>`,!i)).join('')}</div>
    </div>`;
}

export function tour(first,hero=false){
  const list=Object.keys(screens).sort((a,b)=>(b===first)-(a===first));
  return `<div class="rd-guide" data-switch="screens">
    <div class="rd-index">${list.map((key,i)=>choice(key,`<small>${number(i)}</small>${icon(screens[key][0])} ${screens[key][1]} ${icon('chevron-right')}`,!i)).join('')}</div>
    <div class="rd-views">${list.map((key,i)=>{
      const [glyph,title,img,head,desc,doc]=screens[key];
      return panel(key,`<div class="rd-device"><img alt="Uplink · ${title}" data-shot="${img}" ${hero&&!i?'':'loading="lazy"'} src="/design/screens/${img}-dark.png"></div>
        <div class="rd-details">${icon(glyph)}<h3>${head}</h3><p>${desc}</p><a href="/docs/${doc}/">Read the guide ${icon('chevron-right')}</a></div>`,!i);
    }).join('')}</div>
  </div>`;
}

export const demos = {orbit:desktop, signal, studio:mixer, pocket, inbox, cinema, gravity:floor, workshop, atlas:()=>tour('spaces',true)};

