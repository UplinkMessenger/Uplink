import {icon,number} from './concepts.mjs';

export const frames=[
  ['beam','Light bridge','Watch a paper plane carry your draft along the link between the towers.'],
  ['courier','Courier','The Uplink bat holds your words above the clouds.'],
  ['skylight','Skywriting','Your draft lights up the sky in the headline’s place.'],
  ['stars','Constellation','Each word lights another star around your message.'],
  ['echo','Echo','The two beacons show the latest conversation. Typing sends ripples across the sky.'],
  ['moon','Moonrise','A full phone view with your draft projected under the crescent.'],
  ['ribbon','Island chat','The closest island shows the newest message. Older messages fade into the distance.'],
  ['aurora','Aurora','Recent messages rise out of the clouds. Your draft glows in an aurora.'],
  ['comet','Comet','A shooting star pulls your draft above the planet.'],
  ['launch','Launch','The mascot lifts your message from a live chat window as you type.'],
].map(([id,title,description],i)=>({id,title,description,number:number(i),url:'/ideas/orbit/'+number(i)+'/'}));

const glyph = name=>`<svg class="gm-i" aria-hidden="true"><use href="/mock/icons.svg#${name}"/></svg>`;
// A public nickname isn't a login. Keep the chat controls out of credential autofill.
export const chatAutofill = 'data-1p-ignore data-lpignore="true" data-bwignore data-form-type="other"';
// Ordered by apparent distance, independent of the artwork's paint order.
const stationOrder=['west','east','middle','distant','far','ridge','small','arch','tiny'];
const hints={
  beam:'Type to fly the plane…',courier:'Type to give the bat a message…',
  skylight:'Type to write in the sky…',stars:'Type to light up the stars…',
  echo:'Type to send ripples…',moon:'Type to write by the moon…',
  ribbon:'Message…',aurora:'Type to light up the sky…',
  comet:'Type to follow a comet…',launch:'Type to lift off…',
};
export function frameMarkup({id}){
  const halo=id==='ribbon';
  return `<div class="sky-chat gm" id="sky-chat" ${halo?'data-bar="3" ':''}data-nosnippet>
    <header class="gm-head">
      <span class="gm-av" data-hue="mint" style="--size:35px">W</span>
      <span class="gm-head__text"><span class="gm-head__name">Website <span class="sky-live">Public chat</span></span>
        <span class="gm-head__sub sky-status" role="status">Alpha Testers · Connecting…</span>
      </span>
      <button class="gm-iconbtn sky-expand" type="button" aria-label="Expand live chat" aria-expanded="false" title="Expand live chat">${glyph('maximize')}${glyph('minimize')}</button>
    </header>
    <div class="sky-thread gm-thread" role="log" tabindex="0" aria-label="Website public chat" aria-live="polite" aria-relevant="additions"></div>
    <p class="sky-note" role="status" hidden></p>
    <div class="sky-tools" hidden></div>
    <form class="gm-composer" aria-label="Send a public message" autocomplete="off">
      ${id==='ribbon'?`<button type="button" class="sky-room" aria-label="Expand public chat history" aria-expanded="false" aria-controls="sky-chat">
        <span class="sky-live">Public chat ${glyph('maximize')}</span><span class="sky-count"></span>
      </button>`:''}
      <label class="sky-name">${halo?'<svg class="gm-i" aria-hidden="true"><use href="/docs/icons.svg#circle-user"/></svg>':glyph('user-round')}<textarea rows="1" wrap="off" aria-label="Public chat nickname" autocomplete="off" ${chatAutofill} autocapitalize="off" autocorrect="off" spellcheck="false" maxlength="32" placeholder="Nickname" enterkeyhint="next"></textarea>${halo?icon('pencil'):''}</label>
      <button type="button" class="gm-composer__btn" data-picker="replies" title="Suggested messages" aria-label="Suggested messages">${glyph('plus')}</button>
      <input class="gm-composer__input" aria-label="Message the public chat" placeholder="${hints[id]}" maxlength="4000" enterkeyhint="send" autocomplete="off" ${chatAutofill}>
      <button type="button" class="gm-composer__btn" data-picker="emoji" title="Emoji" aria-label="Emoji">${glyph('smile')}</button>
      <button class="gm-composer__send" type="submit" aria-label="Send publicly" title="Send publicly (Enter)">${glyph(halo?'send':'arrow-up')}</button>
    </form>
  </div>`;
}

export function projection({id}){
  if(id==='ribbon')return `<div class="sky-projection" role="group" aria-label="Recent public messages, newest first" data-nosnippet>
    ${stationOrder.map(station=>`<div class="sky-history" data-station="${station}" hidden>
      <button type="button" aria-controls="sky-chat"><b dir="auto"></b><span dir="auto"></span></button></div>`).join('')}
  </div>`;
  const bat={courier:'float',launch:'flight'}[id];
  return `<div class="sky-projection" aria-hidden="true" data-nosnippet>
    <div class="sky-airmail">
      ${bat?`<img src="/design/art/${bat}.webp" alt="">`:''}
      <div class="sky-words" hidden><span dir="auto"></span></div>
      <span class="sky-plane">${icon('send')}</span>
    </div>
    <div class="sky-last sky-left" hidden></div><div class="sky-last sky-right" hidden></div>
    ${id==='stars'?`<svg class="sky-stars" viewBox="0 0 640 135"><path/><g></g></svg>`:''}
    <span class="sky-pulse"></span>
  </div>`;
}

export function frameNav(frame){
  const at=frames.indexOf(frame), prev=frames.at(at-1), next=frames[(at+1)%frames.length];
  if(frame.id==='ribbon')return `<nav class="rd-switch bar-switch" aria-label="Compose bar designs">
    <a href="?bar=all" aria-label="Compare five compose bars" title="Compare five compose bars">${icon('layout-grid')}</a>
    <a href="?bar=5" aria-label="Previous compose bar">${icon('arrow-left')}</a>
    <span aria-live="polite"><b>Compose bars</b></span>
    <a href="?bar=1" aria-label="Next compose bar">${icon('arrow-left')}</a>
    <button type="button" aria-label="Collapse design controls" aria-expanded="true">${icon('x')}${icon('layout-grid')}</button>
    </nav>
    <dialog id="compose-choices" aria-labelledby="compose-title">
      <div class="choices-top"><h2 id="compose-title">Compose bars</h2>
        <button type="button" aria-label="Close comparison">${icon('x')}</button></div>
      <div class="choices-list"></div>
      <div class="choices-footer"><a href="?bar=0">Original bar</a><a href="../frames/">All Orbit headers</a></div>
    </dialog>`;
  return `<nav class="rd-switch" aria-label="Orbit header variations">
    <a href="/ideas/orbit/frames/" title="All Orbit headers" aria-label="All Orbit headers">${icon('layout-grid')}</a>
    <a href="${prev.url}" aria-label="Previous header" title="${prev.title}">${icon('arrow-left')}</a>
    <span>${frame.number}<b>${frame.title}</b></span>
    <a href="${next.url}" aria-label="Next header" title="${next.title}">${icon('arrow-left')}</a>
    <button type="button" aria-label="Collapse design controls" aria-expanded="true">${icon('x')}${icon('layout-grid')}</button>
  </nav>`;
}
export function frameGallery(){
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
    <meta name="robots" content="noindex,nofollow"><title>Orbit · Uplink headers</title>
    <link rel="stylesheet" href="../../gallery.css"></head><body>
    <header><div><img src="/art/uplink-logo.webp" alt="Uplink"><span>Orbit</span>
    <a href="../">Original header</a><a href="../../islands/">Artwork only ${icon('square-arrow-out-up-right')}</a></div></header>
    <main><div class="lead"><div><h1>Orbit <em>headers.</em></h1>
    <p>Try <a href="../07/"><u>Island chat</u></a> or <a href="../07/?bar=all"><u>compare the five compose bars</u></a>. Choose a name and press Enter to send to the public Uplink room. Thumbnails use sample messages.</p></div>
    <div class="modes"><button aria-pressed="true">${icon('laptop')} Desktop</button><button aria-pressed="false">${icon('smartphone')} Mobile</button></div></div>
    <div class="grid">${frames.map(f=>`<a id="${f.id}" href="${f.url}">
      <div class="view"><img src="${f.number}.webp" data-number="${f.number}" width="1440" height="900" alt=""></div>
      <div class="info"><small>${f.number}</small><div><h2>${f.title}</h2><p>${f.description}</p></div>${icon('arrow-left')}</div></a>`).join('')}</div></main>
    <script>
    const buttons=Array.from(document.querySelectorAll('.modes button'));
    buttons.forEach((button,i)=>button.onclick=()=>{
      document.body.classList.toggle('mobile',i===1);
      for(const b of buttons)b.setAttribute('aria-pressed',String(b===button));
      for(const img of document.querySelectorAll('.view img'))img.src=img.dataset.number+(i?'-mobile':'')+'.webp';
    });
    </script></body></html>`;
}

// Expose the room's own name and send handlers in the review build only.
// The header uses the original SDK element, automod, username and message list.
// A rejected send must leave the draft with the composer that originated it.
export function headerChat(source){
  const change=(before,after)=>{
    if(!source.includes(before))throw Error('The chat adapter needs an update for '+before);
    source=source.replace(before,after);
  };
  change('if (m.held)',"if (m.held || m.automod?.action === 'hold')");
  change("row.dataset.g = 'solo';","row.dataset.g = 'solo'; row.dataset.author = by; row.dataset.at = m.at;");
  change("chat = engine.chat;", "chat = engine.chat; const joinedAt = Date.now();");
  change("add(ev.message, true);", "add(ev.message, ev.message.at >= joinedAt);");
  change('add(await engine.send(text), true);','const posted = await engine.send(text); add(posted, true);');
  change('said = true; ask();\n      return true;', 'said = true; ask();\n      return posted;');
  change("const stage = $('stage');",`
  box.headerPost = async (chosen, text) => {
    if (!chosen || !rules.nameFits(chosen)) throw Error(NO_NAME);
    if (text && !rules.fits(text)) throw Error(NO_WORDS);
    if (text && !open) throw Error('The room disconnected. Your draft is still here.');
    if (name !== chosen) {
      name = chosen;
      try { localStorage.setItem(NAME, name); } catch {}
      engine.setAttribute('name', name);
      ask();
    }
    if (!text) return;
    const posted = await speak(text);
    if (!posted) throw Error(note.textContent || 'That did not send.');
    return posted;
  };
  const stage = $('stage');`);
  // Only the older gallery layouts include the ringing phone.
  change("stage.classList.add('is-calling')", "stage?.classList.add('is-calling')");
  change("stage.classList.remove('is-calling')", "stage?.classList.remove('is-calling')");
  return source;
}
