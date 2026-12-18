import {listing, readFile, signedRequest, submission} from './plugin-market.mjs';

// Match FeatureHome.optional in lib/plugins/catalog.dart.
const built = [
  ['captions','Live captions','captions','#8acbff','Read what everyone says during a call.','Each person’s device transcribes their words and shares them with the call. Each line shows who spoke.','live-captions'],
  ['humancheck','Human check','shield','#68dfbf','Ask strangers a question before they reach you.','Hold first messages from new senders on the networks you choose. On supported networks a sender can answer a short question to get through.','human-check'],
  ['watch','Watch together','play','#d4a6ff','Keep a video or song in sync across a call.','Play media from a Files space on everyone’s device. When you pause the video, it pauses for everyone.','watch-together'],
  ['soundboard','Soundboard','wave','#ffa586','Play sound effects for everyone in the call.','Play applause, an air horn or one of your circle’s own short sounds from a set of pads in the call.','soundboard'],
  ['spotify','Spotify','music','#6ee694','Build a shared music queue in a call.','One person plays the queue through Spotify on a Mac or PC. Others in the call can add songs.','spotify'],
  ['voicechanger','Voice changer','mic','#ec9ac9','Change the sound of your voice in calls and messages.','Use on-device effects during a call. Voice messages can use your own ElevenLabs account to keep the timing and expression of your recording.','voice-changer'],
  ['notion','Notion','book','#adc4de','Preview pages and boards in circle chats.','Connect a workspace to your circle to expand shared Notion links under the message.','notion'],
  ['claude','Claude','sparkles','#ffc083','Ask Claude in a circle or start a private task.','Give Claude a task on your computer from another device. Circle members can also use @Claude in spaces where it is enabled.','claude'],
  ['codex','Codex','code','#86d7ff','Start coding tasks from Messages.','Follow work in a private thread on any device, or ask @Codex in a circle with its own API key.'],
  ['discordcloner','Discord cloner','msgs','#aaa6ff','Copy a Discord server into a new circle.','Bring categories, channels, roles and permissions into a circle you own.']
].map(([id,name,symbol,color,tagline,description,docs]) => ({id,name,symbol,color,tagline,description,docs}));

const $ = selector => document.querySelector(selector);
function el(tag, cls, text) {
  const node = document.createElement(tag);
  if (cls) node.className = cls;
  if (text) node.textContent = text;
  return node;
}
function button(text, action, cls) {
  const node = el('button',cls,text);
  node.type = 'button';
  node.onclick = action;
  return node;
}
function icon(name) {
  const svg = document.createElementNS('http://www.w3.org/2000/svg','svg');
  svg.setAttribute('class','u-i');
  svg.setAttribute('aria-hidden','true');
  const use = document.createElementNS(svg.namespaceURI,'use');
  use.setAttribute('href','#i-' + name);
  svg.append(use);
  return svg;
}
function artwork(plugin) {
  const box = el('span','pm-icon');
  if (plugin.developer) {
    const img = new Image(58,58);
    img.alt = '';
    img.src = 'data:image/png;base64,' + plugin.icon;
    box.append(img);
  } else {
    box.style.setProperty('--icon',plugin.color);
    box.append(icon(plugin.symbol));
  }
  return box;
}

const detail = $('#detail');
const submit = $('#submit');
const form = $('#submission');
const permissions = {'core.drop':'Send clipboard text, links and files to connected devices or verified friends. Clipboard requests require one-time consent.',
  'core.sharelocation':'Send a one-time pin from a verified chat. GPS and street maps are optional. Map requests reveal the viewed area to OpenStreetMap.',
  'core.vault':'Opens Uplink Vault on supported devices. Only the app handles secrets and shares them with verified friends.',sort:'Sort messages',move:'Move messages',markread:'Mark as read',mute:'Mute notifications',
  copy:'Copy text',write:'Write text',links:'Open links'};
function show(plugin) {
  const head = el('div','pm-head');
  const title = el('h2',null,plugin.name);
  title.id = 'detail-title';
  const name = el('div');
  name.append(title,el('small',null,plugin.developer ? '@' + plugin.developer + ' · v' + plugin.version + ' · Reviewed' : 'Built into Uplink'));
  head.append(artwork(plugin),name);
  const content = $('#detail-content');
  content.replaceChildren(head,el('p',null,plugin.description));
  if (plugin.developer) {
    if (plugin.shots.length) {
      const shots = el('div','pm-shots');
      plugin.shots.forEach((sha,i) => {
        const img = new Image();
        img.src = '/market/shots/' + sha;
        img.alt = plugin.name + ' screenshot ' + (i+1);
        shots.append(img);
      });
      content.append(shots);
    }
    content.append(el('h3',null,'Permissions'),el('p',null,plugin.permissions.map(p => permissions[p] ?? p).join(' · ') || 'None'));
    content.append(el('h3',null,'Developer support'),el('p',null,plugin.support));
    if (plugin.approval.v === 2) content.append(el('h3',null,'Signed by Team Uplink'),el('small',null,plugin.approval.key));
  }
  content.append(el('h3',null,'Add in Uplink'),el('p',null,'Open Settings › Plugins and search for “' + plugin.name + '”. Availability varies by platform.'));
  const actions = el('div','pm-meta');
  const guide = el('a',null,plugin.developer ? 'About permissions' : 'Read the guide');
  guide.href = '/docs/' + (plugin.developer ? 'plugin-permissions' : plugin.docs ?? 'plugins') + '/';
  const copy = button('Copy link',async () => {
    try {
      await navigator.clipboard.writeText(location.href);
      copy.textContent = 'Link copied';
    } catch { copy.textContent = 'Copy from the address bar'; }
  },'pm-more');
  actions.append(guide,copy);
  content.append(actions);
  history.replaceState(null,'','#plugin=' + encodeURIComponent(plugin.id));
  detail.showModal();
  detail.scrollTop = 0;
}
detail.onclose = () => history.replaceState(null,'',location.pathname + location.search);
document.querySelectorAll('.pm-close').forEach(btn => btn.onclick = () => btn.closest('dialog').close());

let filter = 'all', catalog = [], community = [], problem = '', loading = false, ready = false;
const search = $('#plugin-search');
const filters = document.querySelectorAll('.pm-filters button');
function render() {
  const results = $('#results');
  const query = search.value.trim().toLowerCase();
  results.replaceChildren();
  function section(label, plugins, user) {
    const matches = plugins.filter(p => [p.name,p.tagline,p.description,p.developer && '@'+p.developer,...(p.labels ?? [])]
      .join(' ').toLowerCase().includes(query));
    if (query && !matches.length && !(user && (problem || loading || catalog.length))) return;
    const section = el('section');
    const title = el('h2',null,label);
    title.append(el('small',null,String(matches.length)));
    section.append(title);
    const grid = el('div','pm-grid');
    for (const plugin of matches) {
      const row = button('',() => show(plugin),'pm-row');
      const text = el('span');
      text.append(el('strong',null,plugin.name),el('small',null,plugin.tagline));
      if (user) text.append(el('small',null,'@' + plugin.developer + ' · Reviewed'));
      row.append(artwork(plugin),text,icon('chev'));
      grid.append(row);
    }
    if (matches.length) section.append(grid);
    if (user && (problem || loading || !matches.length && !catalog.length)) {
      const state = el('div','pm-empty');
      state.append(icon('puzzle'),el('span',null,problem || (loading ? 'Loading reviewed plugins…' : 'No community plugins have been published yet.')));
      if (problem) state.append(button('Try again',load));
      else if (!loading) state.append(button('Submit a plugin',openForm));
      section.append(state);
    }
    if (user && !loading && !problem && catalog.length) section.append(button('Load more plugins',next,'pm-more'));
    results.append(section);
  }
  if (filter !== 'built') section('User submitted',community,true);
  if (filter !== 'community') section('Built in',built,false);
  if (!results.childNodes.length) {
    const empty = el('div','pm-empty','No matching plugins.');
    empty.append(button('Clear search',() => {search.value = ''; render(); search.focus();}));
    results.append(empty);
  }
}
filters.forEach(btn => btn.onclick = () => {
  filter = btn.dataset.kind;
  filters.forEach(b => b.setAttribute('aria-pressed',String(b === btn)));
  render();
});
search.oninput = render;
function linked() {
  const id = new URLSearchParams(location.hash.slice(1)).get('plugin');
  const plugin = [...built,...community].find(p => p.id === id);
  if (plugin && !submit.open && !detail.open) show(plugin);
}
window.addEventListener('hashchange', linked);
async function next() {
  loading = true;
  render();
  const page = catalog.splice(0,24);
  for (let i = 0; i < page.length; i += 4) {
    const loaded = await Promise.allSettled(page.slice(i,i+4).map(listing));
    for (const result of loaded) {
      if (result.status === 'fulfilled') community.push(result.value);
      else problem = 'Some plugins could not be checked.';
    }
  }
  loading = false;
  render();
  if (!ready) linked();
  ready = true;
}
async function load() {
  loading = true;
  problem = '';
  community = [];
  catalog = [];
  render();
  try {
    const res = await fetch('/market/catalog',{cache:'no-store',redirect:'error',signal:AbortSignal.timeout(10000)});
    const data = await res.json();
    if (!res.ok || !data.ok || data.v !== 1 || !Array.isArray(data.plugins)) throw Error();
    catalog = data.plugins;
    const id = new URLSearchParams(location.hash.slice(1)).get('plugin');
    const index = catalog.findIndex(p => p.id === id);
    if (index > 0) catalog.unshift(...catalog.splice(index,1));
    await next();
  } catch {
    loading = false;
    problem = 'Community plugins are temporarily unavailable.';
    render();
  }
}

const error = $('#problem');
const preview = $('#preview');
const file = $('#package');
const send = form.querySelector('button[type=submit]');
function openForm() {
  form.hidden = false;
  $('#receipt').hidden = true;
  $('#submit-title').textContent = 'Submit a plugin';
  submit.showModal();
  submit.scrollTop = 0;
}
$('#new-plugin').onclick = openForm;
$('#receipt button').onclick = () => submit.close();
submit.onclose = () => { $('#code').value = ''; };
submit.oncancel = e => { if (send.disabled) e.preventDefault(); };
file.onchange = async () => {
  const selected = file.files[0];
  error.textContent = preview.textContent = '';
  if (!selected) return;
  try {
    const p = await readFile(selected);
    if (selected !== file.files[0]) return;
    preview.textContent = p.name + ' · v' + p.version + ' · ' + p.id;
    $('#author').value = p.developer ?? '';
    $('#support').value = p.support ?? '';
  } catch (e) { error.textContent = e.message; }
};
form.onsubmit = async event => {
  event.preventDefault();
  if (send.disabled) return;
  error.textContent = '';
  const lock = value => {
    for (const input of form.elements) input.disabled = value;
    submit.querySelector('.pm-close').disabled = value;
    send.textContent = value ? 'Sending…' : 'Send for review';
  };
  lock(true);
  try {
    const pack = await readFile(file.files[0]);
    const data = await submission(pack,$('#shots').files,{
      developer:$('#author').value, support:$('#support').value.trim(), notes:$('#notes').value.trim(),
      list:$('#list').checked, webCode:$('#code').value
    });
    const path = '/market/submissions';
    const request = await signedRequest(path,data);
    $('#code').value = '';
    const res = await fetch(path,{...request,signal:AbortSignal.timeout(60000)});
    const reply = await res.json();
    if (!res.ok || !reply.ok || !reply.submission?.sid) {
      const issues = reply.issues?.slice(0,4).map(i => i.message).join('\n');
      throw Error((issues || reply.message || 'Submission failed.') + '\nCopy a fresh code before retrying.');
    }
    form.reset();
    preview.textContent = '';
    form.hidden = true;
    $('#submit-title').textContent = 'Sent for review';
    $('#confirmation').textContent = pack.name + ' v' + pack.version + ' is in the queue. ' +
      (data.list === 'now' ? 'You asked to list it after approval.' : 'It will stay unlisted after approval.');
    $('#receipt').hidden = false;
    $('#receipt button').focus();
  } catch (e) {
    error.textContent = e instanceof TypeError || e instanceof SyntaxError || e.name === 'TimeoutError'
      ? 'Could not confirm delivery. Check My submissions in Uplink before retrying with a fresh code.' : e.message;
    error.scrollIntoView({block:'nearest'});
  } finally { lock(false); }
};
linked();
load();
