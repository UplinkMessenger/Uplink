import {icon} from './concepts.mjs';

export function islands() {
  return `<div class="rd-scene" aria-hidden="true">
    <img fetchpriority="high" class="rd-back" src="/design/art/sky.webp" alt="">
    <i class="rd-rock distant"></i><i class="rd-rock far"></i><i class="rd-rock small"></i><i class="rd-rock middle"></i>
    <svg preserveAspectRatio="none"><defs><linearGradient id="beam">
      <stop stop-color="#ffaeff"/><stop offset=".45" stop-color="#90faff"/><stop offset="1" stop-color="#ffcaff"/>
    </linearGradient></defs><path fill="none" stroke="url(#beam)" stroke-width="1.7"/></svg>
    <img class="rd-mesa west" src="/design/art/island.webp" alt="">
    <img class="rd-mesa east" src="/design/art/island.webp" alt="">
  </div>
  <button class="rd-freeze" type="button" aria-label="Pause island motion" aria-pressed="false" title="Pause island motion">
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
