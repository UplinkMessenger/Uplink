import {readFileSync} from 'node:fs';
import {icon} from './concepts.mjs';

const sdk=JSON.parse(readFileSync(new URL('../../site/sdk/integrity.json',import.meta.url),'utf8'));

const uses=[
  ['globe','Web embeds','Add a room to an HTML page, React app or Next.js site.','web/'],
  ['ticket','Interactive cards','Send tickets or orders with buttons that open your app.','embeds/'],
  ['megaphone','Comment feeds','Choose who can post and let readers reply in threads.','web/#feed'],
  ['bot','Bots and automation','Reply to commands or post build results from your server.','global-chat/#bot'],
  ['crown','Members-only spaces','Limit access with member keys. Check SDK and relay support.','members-only/'],
  ['lock','End-to-end encryption','Participants hold the keys. Anyone with a public invite can read that room.','keys/']
];

// Pin the library and HTML example to the same published SDK release.
const kits=[
  ['TypeScript',`npm install @uplinkmessenger/uplink-sdk@${sdk.version}`,'Build a browser client or run a bot in Node.js, Deno or Bun.'],
  ['Rust','cargo add uplink-core@0.1.1','Use the core library in a Rust service with the Tokio runtime.'],
  ['Go','go get github.com/UplinkMessenger/uplink-sdk/go@latest','Run a chat client or bot in a Go service. Use Go 1.26 or later.'],
  ['Dart','dart pub add uplink_sdk','Add Uplink messaging to a Dart project with Dart 3.5 or later.'],
  ['Flutter','flutter pub add uplink_sdk','Build chat into your own Flutter screens on mobile, desktop or the web.'],
  ['CLI','cargo install uplink-cli','Create spaces, send messages and manage moderators from your terminal.','cli','CLI reference'],
  ['HTML',`&lt;script src="https://satellite.im/sdk/${sdk.file}" integrity="${sdk.integrity}" crossorigin="anonymous" defer&gt;&lt;/script&gt;
&lt;uplink-chat space="YOUR_SPACE_LINK" mode="chat" theme="dark"&gt;&lt;/uplink-chat&gt;`,'Replace YOUR_SPACE_LINK with your invite link and paste both lines into your page.','web','Embed guide']
];

function sdkGuide(){
  return `<section id="sdk" class="sdk-details" aria-labelledby="sdk-title">
    <div class="deep-copy">
      <h2 id="sdk-title">Build with the <em>Uplink SDK.</em></h2>
      <p>Embed a chat room or build your own interface. Your community can join the same conversation in Uplink.</p>
    </div>
    <div class="sdk-guide">
      <ul>${uses.map(([glyph,title,text,path])=>`<li>
        <a href="/docs/sdk/${path}">${icon(glyph)}<strong>${title}</strong><span>${text}</span></a>
      </li>`).join('')}</ul>
      <div class="sdk-install">
        <div class="sdk-kits" role="group" aria-label="Choose an SDK or web embed">
          ${kits.map(([name],i)=>`<button type="button" data-kit="${i}" aria-pressed="${i===0}" aria-controls="sdk-install-${i}">${name}</button>`).join('')}
        </div>
        ${kits.map(([name,command,info,path='install',label='Install guide'],i)=>`<div id="sdk-install-${i}" class="sdk-command" ${i?'hidden':''}>
          <div>${icon('terminal')}<code${name==='HTML'?' class="sdk-embed" tabindex="0"':''}>${command}</code>
            <button type="button" aria-label="Copy ${name==='HTML'?'HTML embed':name+' install command'}">${icon('copy')}<span>Copy</span></button>
          </div>
          <p>${info} <a href="/docs/sdk/${path}/">${label}</a></p>
        </div>`).join('')}
        <p class="sdk-confirm" role="status"></p>
      </div>
      <div class="sdk-more">
        <a href="/docs/sdk/">${icon('book-open')}SDK docs</a>
        <a href="/docs/uplink-admin/">${icon('settings')}Uplink Admin</a>
        <a href="https://github.com/UplinkMessenger/uplink-sdk" target="_blank" rel="noopener">${icon('code')}View on GitHub</a>
      </div>
    </div>
  </section>`;
}

// Both crops use the same resource. The walls can grow with the content
// while the circular core and rings keep their painted proportions.
const corePicture=`<picture>
  <source media="(max-width:820px)" srcset="/design/core/vault.webp">
  <img src="/design/core/chasm.webp" loading="lazy" decoding="async" alt="">
</picture>`;

const relay=`<div class="deep-radio" aria-hidden="true">
      <img loading="lazy" decoding="async" src="/design/core/resonance.webp" alt="">
      <svg class="deep-beam" viewBox="0 0 1774 887" preserveAspectRatio="none">
        <path d="M317 295 Q887 513 1475 296" pathLength="100"/>
        <path d="M317 295 Q887 513 1475 296" pathLength="100"/>
      </svg>
    </div>`;

export function underground(get,platforms,facts,quiet=false){
  // A single bottom-aligned painting fits the download section. The longer
  // version extends the walls behind the SDK while keeping the base round.
  const lava=`<div class="deep-art" aria-hidden="true">
      <div class="core-wall">${corePicture}</div>
      ${quiet?'':`<div class="core-base">${corePicture}</div>`}
    </div>`;
  return `<div class="deep-scene ${quiet?'horizon':'furnace'}">
    ${quiet?'':lava+relay}
  ${sdkGuide()}
  <section id="core" class="rd-end${quiet?' furnace':''}" aria-labelledby="core-h">
    ${quiet?lava:''}
    <div class="deep-copy">
      <h2 id="core-h">Bring your <em>crew.</em></h2>
      <p>Free on Android, Mac, Windows, Linux and the web.</p>
      <div class="rd-actions">${get} ${platforms}</div>
      ${facts}
    </div>
  </section>
  </div>`;
}
