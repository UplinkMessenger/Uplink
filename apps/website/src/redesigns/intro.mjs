import {icon} from './concepts.mjs';

// Independent, clean previews. The shared scene, chat and remaining page stay
// mounted exactly as on /preview/. The production release aliases come from
// the existing platform chooser and tool/deploy-site.mjs.
export const intros = [
  {id:'together', title:'Together', tag:'Free, open-source messenger',
   heading:'A place for <em>your people.</em>',
   lead:'Trade voice notes, hop on video, and share photos at full size in one private group chat.'},
  {id:'hello', title:'Hello', tag:'Uplink Messenger',
   heading:'Say hello. <em>See it in the sky.</em>',
   lead:'Try Uplink in the public chat below. Watch your words appear above an island as you type.'},
  {id:'devices', title:'Every screen', tag:'Get Uplink for free',
   heading:'One chat. <em>Every screen.</em>',
   lead:'Chat, call, and share files at full size on your phone or computer.'},
  {id:'signal', title:'Private chat for your crew', tag:'Free, open-source messenger',
   heading:'Private chat for <em>your crew.</em>',
   lead:'Share full-size photos, send voice notes, and make video calls. Uplink encrypts it all on your device.'},
  {id:'signal-voice', style:'signal', title:'Turn a chat into a call', tag:'Free, open-source messenger',
   heading:'Turn a chat <em>into a call.</em>',
   lead:'Some stories are better out loud. Start a voice or video call right from your group chat.'},
  {id:'signal-islands', style:'signal', title:'Light up an island', tag:'Free, open-source messenger',
   heading:'Light up <em>an island.</em>',
   lead:'Type in the public chat below to see your words float above an island. Press Enter to send.'},
];

export const orbitIntro=intros.find(intro=>intro.id==='signal');

function devices(get){
  // Use exactly the same urls as the site's download control.
  const sources=new Map(Array.from(get.matchAll(/<a class="getit-item"[^>]+>/g),([link])=>[
    link.match(/data-feed="([^"]+)"/)?.[1]||'web',link.match(/href="([^"]+)"/)[1]
  ]));
  const device=(key,glyph,text)=>`<a href="${sources.get(key)}" ${key==='web'?'target="_blank" rel="noopener"':''}><svg class="u-i" aria-hidden="true"><use href="#i-${glyph}"/></svg>${text}</a>`;
  return `<div class="device-links" role="group" aria-label="Choose a platform">
    ${device('mac','laptop','Mac')}
    ${device('windows','monitor','Windows')}
    <details class="linux-choice">
      <summary>${icon('code')}Linux<svg aria-hidden="true" class="u-i"><use href="#i-chev"/></svg></summary>
      <div>
        <a href="${sources.get('linux')}">Ubuntu / Debian <small>.deb</small></a>
        <a href="${sources.get('linux-tar')}">Other Linux <small>.tar.gz</small></a>
      </div>
    </details>
    ${device('apk','phone','Android')}
    ${device('web','globe','Web')}
  </div>`;
}

export function introCopy({id,style=id,tag,heading,lead},version,download){
  const chat=`<a class="rd-link intro-chat" href="#live">${icon('message-circle')}Try live chat</a>`;
  const web=`<a class="intro-web" href="/app/" target="_blank" rel="noopener">Open in browser ${icon('square-arrow-out-up-right')}</a>`;
  const more=`<a class="intro-more" href="/download/">All downloads ${icon('download')}</a>`;
  // The local preview has no release feed. Expose the same stable links as
  // the deploy host, so OS selection and the full menu also work locally.
  const get=download.replace(/(<(?:a|span)[^>]*data-feed="[^"]+"[^>]*) hidden>/g,'$1>');
  const actions={
    together: ()=>`${get} ${chat} <div class="intro-sub">${web} ${more}</div>`,
    hello: ()=>`${chat} ${get}`,
    devices: ()=>`${devices(download)}<div class="intro-sub">${chat}</div>`,
    signal: ()=>`${get} ${web} ${more} ${chat}`,
  };
  return `<div class="rd-copy" data-intro="${style}">
    <div class="rd-eyebrow"><span>${version}</span>${tag}</div>
    <h1>${heading}</h1>
    <div class="rd-summary">
      <p>${lead}</p>
      <div class="rd-actions">${actions[style]()}</div>
    </div>
  </div>`;
}
