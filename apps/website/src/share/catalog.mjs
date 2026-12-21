import {sections,developer,sdk} from '../../docs/pages.mjs';
import {cardPath,redirects} from '../../../../tool/lib/share_images.mjs';

// A bar marks a deliberate line break. The last line uses the same Saira
// italic as the corresponding heading on the website.
const highlights = [
  ['/', 'Private chat|for your crew.', 'sky', 'islands', ''],
  ['/docs/', 'Uplink|docs.', 'north', 'atlas', 'Guides & reference'],
  ['/docs/sdk/', 'Uplink|SDK.', 'ember', 'cube', 'Build with Uplink'],
  ['/download/', 'Get|Uplink.', 'sunset', 'devices', 'Download'],
  ['/calls/', 'Voice &|video calls.', 'sky', 'headphones', 'Uplink Calls'],
  ['/inbox/', 'One inbox.|All your chats.', 'north', 'mail', 'Uplink Inbox'],
  ['/desktop/', 'Your texts,|on desktop.', 'orbit', 'laptop', 'Uplink Desktop'],
  ['/security/', 'Private|by design.', 'vault', 'lock', 'Uplink Security'],
  ['/relays/', 'Uplink|relays.', 'stars', 'dish', 'Network'],
  ['/docs/developer/', 'Developer|docs.', 'night', 'terminal', 'Uplink Engineering'],
  ['/plugins/', 'Uplink|plugins.', 'orbit', 'plug', 'Plugin marketplace'],
  ['/partners/', 'Partner|with Uplink.', 'garden', 'flight', 'Partnerships'],
  ['/about/', 'Uplink at|a glance.', 'sky', 'hello', 'About Uplink'],
  ['/provenance/', 'From Satellite.im|to Uplink.', 'sunset', 'scene', 'Provenance'],
  ['/audit/', 'Security|audit.', 'deep', 'lens', 'Uplink Security'],
  ['/provenance/audits/', 'Audit|reports.', 'north', 'shield', 'Provenance'],
  ['/provenance/contracts/', 'Smart|contracts.', 'ember', 'quill', 'Provenance'],
  ['/docs/the_book/', 'The complete|guide.', 'garden', 'atlas', 'Uplink Books'],
  ['/docs/under_the_hood/', 'Under|the hood.', 'core', 'scene', 'Uplink Books'],
  ['/app/', 'Uplink for|the web.', 'north', 'laptop', 'Messenger'],
  ['/app/admin/', 'Uplink|Admin.', 'vault', 'crown', 'Manage your spaces'],
  ['/add/', 'Add a|friend.', 'garden', 'hello', 'Uplink'],
  ['/c/', 'Join a|circle.', 'sky', 'heart', 'Uplink'],
  ['/join/', 'Join a|space.', 'stars', 'rocket', 'Uplink'],
  ['/d/', 'Shared|files.', 'north', 'files', 'Uplink'],
  ['/tests/', 'Live test|results.', 'sky', 'dish', 'Uplink Engineering'],
  ['/pair/', 'Link a|device.', 'night', 'phone', 'Uplink'],
];

// Group subjects by what each page actually describes, independently of
// the sidebar order. Topics in related chapters use different landscapes.
const subjects={
  rocket:'first-run coming-soon plugin-quick-start sdk/install sdk/roadmap',
  key:'how-accounts-work start-over sdk/keys plugin-permissions',
  lock:'account encryption app-lock sdk/members-only',
  shield:'roles spam human-check privacy sdk/moderation',
  map:'routes getting-around self-hosting developer/flows',
  globe:'networks developer/relay-api sdk/global-chat',
  compass:'open-spaces plugin-guidelines developer/architecture sdk/reference',
  headphones:'calls voice-changer auto-leveler',
  music:'music-activity soundboard spotify',
  mic:'record-call scribe',
  controller:'game-activity discord watch-together',
  bubbles:'live-captions translate spaces sdk/chat sdk/dashboard',
  heart:'blends friends feedback replies',
  plug:'plugins build-a-plugin plugin-testing',
  files:'files plugin-format',
  sync:'pairing share-links',
  quill:'notes terms plugin-phrases',
  wallet:'wallet shop',
  bottle:'stardust',
  crown:'uplink-admin sdk/embeds',
  moon:'quiet-hours',
  lens:'link-previews cleaner developer/api',
  gear:'install settings performance developer/build',
  clock:'schedule',
  bell:'notifications sdk/push',
  keyboard:'keyboard-shortcuts codes',
  mail:'texts kinds plugin-submit',
  phone:'sms-spaces google-messages',
  laptop:'computers browser-extension sdk/web',
  terminal:'sdk/cli developer/app-api plugin-rules',
  cube:'post-quantum',
  telescope:'relays host-relay sdk/hub',
  dish:'developer/hub vpn sdk/spaces',
  question:'unknown-numbers',
  listen:'notion',
  smile:'profile',
  float:'appearance',
  surprise:'claude',
  flight:'alpha quick-actions',
  atlas:'tldr',
};
const subjectByPage=new Map(Object.entries(subjects).flatMap(([object,keys])=>keys.split(' ').map(k=>[k,object])));
const breaks={
  'first-run':'Your first|launch', 'how-accounts-work':'How your|account works',
  profile:'Your profile|and number', 'getting-around':'Finding your|way around',
  circles:'Create a circle|& invite friends', roles:'Roles and|permissions',
  'share-links':'Share files|as a link', 'watch-together':'Watch|together',
  'unknown-numbers':'Unknown|numbers', 'plugin-testing':'Try it in|Developer mode',
  'plugin-rules':'Tags, tabs|and buttons','plugin-phrases':'Phrases|and tokens',
  'plugin-permissions':'Plugin|permissions','plugin-submit':'Submit to the|Marketplace',
  'plugin-guidelines':'Marketplace|guidelines', 'plugin-quick-start':'Your first|plugin',
  texts:'Texts and|conversations', 'google-messages':'Beside Google|Messages',
  networks:'Telegram, Signal|and more', computers:'Mac, Windows|and Linux apps',
  pairing:'Link your phone|for texts', 'browser-extension':'The browser|extension',
  shop:'The shop and|your look', 'post-quantum':'Post-quantum|encryption',
  'start-over':'Start over|with new keys', settings:'Settings at|a glance',
  appearance:'Looks, colours|and fonts', relays:'Uplink’s relays|and the map',
  'host-relay':'Host a relay|for your circles','self-hosting':'Self-host|a relay',
  'developer/architecture':'How the app|is built', 'developer/flows':'How the parts|work together',
  'developer/build':'Build, test|and run it', 'developer/api':'API overview|and Postman',
  'developer/hub':'Hub & pairing|protocols', 'sdk/install':'Install the|Uplink SDK',
  'sdk/keys':'SDK keys','sdk/chat':'Chat', 'sdk/spaces':'Spaces|and links',
  'sdk/dashboard':'Create a|chat room', 'sdk/global-chat':'Global chat|and bots',
  'sdk/web':'Website|chat widget','sdk/embeds':'Interactive|message cards',
  'sdk/members-only':'Members-only|spaces', 'sdk/reference':'Names in|each language',
  'sdk/roadmap':'What comes|next', 'sdk/push':'Push|notifications',
  'uplink-admin':'Uplink Admin|guide', 'claude':'Claude in|a circle', 'tldr':'TL;DR|dashboard',
};
const palettes={
  Website:['sky'], Guides:['sky','north','orbit','garden','stars','vault','night'],
  Developers:['deep','ember','vault','stars','night','orbit'],
  SDK:['ember','night','deep','stars','orbit','vault','north'],
};
export const cards=[];
function add(path,title,scene,prop,section,group){
  cards.push({path,title,scene,prop,section,group,file:cardPath(path).split('/').pop(),
    aliases:Object.keys(redirects).filter(p=>redirects[p]===path)});
}
for(const [path,title,scene,object,label] of highlights){
  const group=path.includes('_')?'Books':['/add/','/c/','/pair/','/join/','/d/'].includes(path)?'Sharing':'Website';
  add(path,title,scene,object,label,group);
}
for(const [group,book,label] of [['Guides',sections,'Uplink Docs'],['Developers',developer,'Developer Docs'],['SDK',sdk,'Uplink SDK']]){
  const themes=palettes[group];
  let i=0;
  for(const chapter of book){
    for(const {slug,title} of chapter.pages){
      if(['index','developer','sdk'].includes(slug))continue;
      const prop=subjectByPage.get(slug)??(slug==='circles'?'hello':null);
      if(!prop)throw Error('Assign a share illustration for '+slug);
      const words=title.split(' ');
      const line=breaks[slug]??(words.length>1?words.slice(0,-1).join(' ')+'|'+words.at(-1):title);
      let scene=themes[i++%themes.length];
      while(cards.some(c=>c.prop===prop&&c.scene===scene)&&themes.some(theme=>!cards.some(c=>c.prop===prop&&c.scene===theme)))scene=themes[i++%themes.length];
      add('/docs/'+slug+'/',line,scene,prop,label,group);
      cards.at(-1).chapter=chapter.title;
      cards.at(-1).pageTitle=title;
    }
  }
}
if(new Set(cards.map(c=>c.file)).size!==cards.length)throw Error('Duplicate card path');
