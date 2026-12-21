import {icon} from './concepts.mjs';
import {turbines, windsock, falls} from './landmarks.mjs';

export function islands() {
  return `<div class="rd-scene" aria-hidden="true">
    <div class="rd-back">
      <img fetchpriority="high" class="rd-sky-base" src="/design/art/sky-still.webp" alt="">
      <img fetchpriority="high" class="rd-planet" src="/design/art/planet.webp" alt="">
    </div>
    <img class="rd-crescent" src="/design/art/sky-still.webp" alt="">
    <div class="rd-shower"><i></i><i></i><i></i></div>
    <svg class="rd-relays" fill="none" aria-hidden="true">
      <defs>
        <linearGradient id="beam">
          <stop stop-color="#ffaeff"/><stop offset=".45" stop-color="#90faff"/><stop offset="1" stop-color="#ffcaff"/>
        </linearGradient>
        <linearGradient id="horizon">
          <stop stop-color="#ffe2ff"/><stop offset=".5" stop-color="#b8faff"/><stop offset="1" stop-color="#ffdeff"/>
        </linearGradient>
      </defs>
      <path class="rd-relay-sides" stroke="url(#horizon)" stroke-width="1.1" opacity=".57"/>
      <path class="rd-relay-far" stroke="url(#horizon)" stroke-width="1" opacity=".39"/>
    </svg>
    <i class="rd-rock distant">${turbines()}</i><i class="rd-rock far">${windsock()}</i>
    <i class="rd-rock small"></i><i class="rd-rock middle">${falls()}</i>
    <i class="rd-rock tiny"></i><i class="rd-rock ridge"></i><i class="rd-rock arch"></i>
    <img class="rd-vapour" src="/design/art/mist.webp" alt="">
    <svg aria-hidden="true"><path class="rd-relay-main" fill="none" stroke="url(#beam)" stroke-width="1.7"/></svg>
    <img class="rd-mesa west" src="/design/art/island.webp" alt="">
    <div class="rd-mesa east">
      <img src="/design/art/dome.webp" alt="">
      <img class="rd-telescope" src="/design/art/telescope.webp" alt="">
      ${falls(true)}
    </div>
    <img class="rd-cirrus" src="/design/art/cirrus.webp" alt="">
    <img class="rd-clouds" src="/design/art/clouds.webp" alt="">
  </div>
  <button class="rd-freeze" type="button" aria-label="Pause scene motion" aria-pressed="false" title="Pause scene motion">
    <svg width="18" height="18" viewBox="0 0 20 20" aria-hidden="true"><path d="M6 3v14M14 3v14" stroke="currentColor" stroke-width="3"/></svg>${icon('play')}
  </button>`;
}
export function artPage(){
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
    <title>Uplink · Floating islands</title><link rel="stylesheet" href="/design/design.css">
    <script type="module" src="/design/design.js"></script></head>
    <body class="rd-landscape"><main aria-label="Two floating radio stations above the clouds">
    ${islands()}
    <a href="/ideas/">${icon('arrow-left')} Gallery</a>
    </main></body></html>`;
}
