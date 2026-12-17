// The home page's calls (Matt, 2026-12-12: "create a thing on the website for people to test out voice chat by "Start
// a Call" that makes a temporary voice space and they can share a code or link to their friends and put it in the
// "join a call" section"). A call is a voice space whose seed comes from its code (site/call-code.js), joined as the
// join page joins one (site/voice.js), with two things of its own: everything goes through the relay, so strangers
// given a code are not given each other's addresses, and six is the most. Voice only. Nothing is connected or asked of
// the visitor until a call is started, or a link with one in it is opened.
import { identity, connectHub, Hangout, openMic } from './voice.js';
import { newCode, readCode, seedOf, spaced } from './call-code.js';

const box = document.getElementById('call');
const $ = (id) => document.getElementById(id);
const MOST = 6;
const local = /^(localhost|127\.0\.0\.1)$/.test(location.hostname);
// The relay's hub, or on a computer's own copy of the site the one a test names (?hub=ws://…).
const HUB = (local && new URLSearchParams(location.search).get('hub')) || 'wss://satellite.im/hub';
const rules = window.heroAutomod ?? { nameFits: () => true };
const NAME = 'uplink-call:name';
const MIC = '<svg viewBox="0 0 24 24"><path d="M12 19v3"/><path d="M19 10v2a7 7 0 0 1-14 0v-2"/><rect x="9" y="2" width="6" height="13" rx="3"/></svg>';
const MIC_OFF = '<svg viewBox="0 0 24 24"><path d="M12 19v3"/><path d="M15 9.34V5a3 3 0 0 0-5.68-1.33"/><path d="M16.95 16.95A7 7 0 0 1 5 12v-2"/><path d="M18.89 13.23A7 7 0 0 0 19 12v-2"/><path d="m2 2 20 20"/><path d="M9 9v3a3 3 0 0 0 5.12 2.12"/></svg>';

let hub = null, call = null, code = null, timer = 0, busy = false, tries = 0, turn = 0, wasStuck = false;
const levels = new Map();

const say = (words, bad = false) => { const n = $('call-note'); n.textContent = words; n.hidden = !words; n.classList.toggle('is-bad', bad); };
const face = (name) => ([...name.trim()][0] ?? '?').toUpperCase();
const link = () => `${location.origin}/#call=${spaced(code.code)}`;
const many = (n) => (n === 1 ? '1 person is' : n + ' people are');
const show = (state) => { box.dataset.state = state; for (const part of box.querySelectorAll('[data-for]')) part.hidden = !part.dataset.for.split(' ').includes(state); };

const nameIn = $('call-name'), codeIn = $('call-code');
try { nameIn.value = localStorage.getItem(NAME) ?? ''; } catch (_) {}

/** The name to go by, or null where it may not be one. */
function myName() {
  const n = nameIn.value.trim().slice(0, 24);
  if (n && !rules.nameFits(n)) { say('Please choose another name. That one isn’t allowed here.', true); nameIn.focus(); return null; }
  try { localStorage.setItem(NAME, n); } catch (_) {}
  return n || 'Guest';
}

/** Lets go of the call and the connection, wherever they stand. */
function drop() {
  turn++;
  wasStuck = false;
  clearInterval(timer);
  levels.clear();
  if (call) { call.onChange = null; call.leave(); call = null; }
  if (hub) { hub.ws.onclose = null; hub.ws.close(); hub = null; }
}

/** Connects to the call [found], without joining: who is in it is shown from then on. */
async function look(found) {
  drop();
  const mine = turn;
  code = found;
  const seed = await seedOf(found);
  // Twice, if need be: the relay waits ten seconds for a greeting's answer, and a slow phone may still be drawing the page.
  const connect = async () => connectHub(HUB, await identity(false));
  const up = await connect().catch((e) => { if (mine !== turn) throw e; return connect(); });
  if (mine !== turn) { up.ws.close(); return false; }
  hub = up;
  call = new Hangout(hub, seed, paint, { relayOnly: true, most: MOST });
  await call.prepare();
  return true;
}

/** What the buttons that start or join say meanwhile; their own words again where nothing is given. */
function doing(words) {
  box.classList.toggle('is-busy', !!words);
  for (const id of ['call-start', 'call-enter', 'call-again']) {
    const text = $(id).firstElementChild.lastChild;
    text.own ??= text.data;
    text.data = words || text.own;
  }
}

const mac = /Mac/.test(navigator.platform) && !navigator.maxTouchPoints;
const HOW = 'Click the icon beside the page’s address to allow it' + (mac ? ', and check your browser is on in System Settings › Privacy & Security › Microphone.' : '.');
const REFUSED = 'Your browser isn’t letting this page use the microphone. ' + HOW + ' Then try again.';

/** Why the microphone couldn't be had, in words. */
const micTrouble = (e) => ({
  NotAllowedError: REFUSED,
  SecurityError: REFUSED,
  NotFoundError: 'No microphone was found on this device. Plug one in, then try again.',
  NotReadableError: 'Your microphone won’t start. Another app may be using it. Close that, then try again.',
})[e.name] ?? 'Your microphone couldn’t be started here. Another browser, such as Chrome or Safari, may do better.';

let activeCall;
function left(reason) {
  if (!activeCall) return;
  window.uplinkStats?.('site_call_left', { route: activeCall.route, reason, duration_ms: Date.now() - activeCall.at });
  activeCall = null;
}

async function enter(found, route) {
  const name = myName();
  if (busy || !name || call?.joined) return;
  window.uplinkStats?.('site_call_started', { route });
  let failure = 'unsupported', joined = false;
  busy = true;
  const mine = ++tries;
  let mic = null, slow = 0;
  try {
    if (!navigator.mediaDevices?.getUserMedia) throw new Error('This browser can’t make calls. Try Chrome, Safari, Firefox or Edge.');
    // The microphone first, and said on the button: nothing else happens until the visitor answers the browser, and a
    // small "Connecting…" meanwhile read as a button that does nothing (Matt, 2026-12-12). Unanswered for a while, it
    // can be pressed again.
    failure = 'microphone';
    doing('Allow your microphone…');
    say('Your browser is asking to use your microphone. Choose Allow to go on.');
    slow = setTimeout(() => {
      if (mine !== tries || mic) return;
      window.uplinkStats?.('site_call_permission', { route, result: 'waiting' });
      busy = false;
      doing('');
      say('Still waiting for your OK to use the microphone. ' + HOW + ' Then press the button again.', true);
    }, 8000);
    const got = await openMic().catch((e) => {
      failure = ['NotAllowedError', 'SecurityError'].includes(e.name) ? 'denied' : e.name === 'NotFoundError' ? 'missing' : 'microphone';
      window.uplinkStats?.('site_call_permission', { route, result: failure });
      throw new Error(micTrouble(e));
    });
    if (mine !== tries) { for (const t of got.getTracks()) t.stop(); return; }
    mic = got;
    window.uplinkStats?.('site_call_permission', { route, result: 'granted' });
    failure = 'connection';
    busy = true;
    doing('Connecting…');
    say('');
    if (!(hub?.up && call && code?.code === found.code) && !(await look(found))) return;
    await call.join({ name, guest: true, mic });
    // The relay answers with who is there already, or that there is no room.
    const now = call;
    for (let i = 0; i < 100 && !now.joined && !now.full && !now.refused && !now.lost; i++) await new Promise((r) => setTimeout(r, 100));
    if (now !== call) return;
    failure = call.full ? 'full' : call.refused ? 'refused' : call.lost ? 'connection' : 'timeout';
    if (call.full) throw new Error(`This call is full. ${MOST} people is the most here; Uplink itself takes more.`);
    if (!call.joined) throw new Error('Calls can’t be connected right now. Please try again in a moment.');
    say('');
    history.replaceState(null, '', location.pathname + location.search);
    show('call');
    paint();
    timer = setInterval(listen, 200);
    joined = true;
    activeCall = { route, at: Date.now() };
    window.uplinkStats?.('site_call_joined', { route });
  } catch (e) {
    if (mine !== tries) return;
    // An invitation stays connected where only the microphone was missing.
    if (mic) drop();
    say(e.message, true);
    if (box.dataset.state === 'call') show('start');
  } finally {
    if (!joined) window.uplinkStats?.('site_call_failed', { route, reason: mine === tries ? failure : 'cancelled' });
    clearTimeout(slow);
    if (mic && !call?.joined) for (const t of mic.getTracks()) t.stop();
    if (mine === tries) { busy = false; doing(''); }
  }
}

/** How loud each one is, for the rings round whoever is talking. */
async function listen() {
  const now = call;
  if (!now?.joined) return;
  for (const [id, pc] of now.peers) {
    for (const s of (await pc.getStats()).values()) {
      if (typeof s.audioLevel !== 'number') continue;
      if (s.type === 'inbound-rtp' && s.kind === 'audio') levels.set(id, s.audioLevel);
      if (s.type === 'media-source' && s.kind === 'audio') levels.set('me', s.audioLevel);
    }
  }
  if (now === call) paint();
}

function paint() {
  if (!call) return;
  if (box.dataset.state === 'invited') {
    const n = call.here.length;
    $('call-here').textContent = n >= MOST ? 'This call is full right now.' : n ? many(n) + ' in this call.' : 'Nobody is in this call yet. You can be the first.';
  }
  if (box.dataset.state !== 'call') return;
  if (call.lost) return over('The connection was lost', 'Join again with the same code.');
  if (!call.joined) return;
  const all = [{ id: 'me', name: call.name, me: true, muted: call.muted, state: 'connected' }];
  for (const [id, m] of call.members) {
    const name = (m.name || 'Guest').slice(0, 24);
    all.push({ id, name: rules.nameFits(name) ? name : 'Guest', muted: m.muted, audio: m.stream, state: call.stuck.has(id) ? 'failed' : call.peers.get(id)?.connectionState ?? 'new' });
  }
  const list = $('call-people'), kept = new Map([...list.children].map((li) => [li.dataset.id, li]));
  const rows = all.map((p) => {
    let li = kept.get(p.id);
    if (!li) {
      li = document.createElement('li');
      li.dataset.id = p.id;
      li.innerHTML = '<span class="cl-face"></span><span class="cl-who"><b></b><small></small></span><span class="cl-mic"></span>';
      if (!p.me) { const a = document.createElement('audio'); a.autoplay = true; li.append(a); }
    }
    const on = p.state === 'connected';
    li.querySelector('.cl-face').textContent = face(p.name);
    li.querySelector('b').textContent = p.name;
    const under = p.me ? 'You' : on ? (p.muted ? 'Muted' : 'Connected') : p.state === 'failed' ? 'Couldn’t connect' : 'Connecting…';
    const small = li.querySelector('small');
    if (small.textContent !== under) small.textContent = under;
    const mic = li.querySelector('.cl-mic');
    if (mic.dataset.off !== String(!!p.muted)) { mic.dataset.off = String(!!p.muted); mic.innerHTML = p.muted ? MIC_OFF : MIC; }
    li.classList.toggle('is-talking', on && !p.muted && (levels.get(p.id) ?? 0) > 0.02);
    const a = li.querySelector('audio');
    if (a && p.audio && a.srcObject !== p.audio) { a.srcObject = p.audio; a.play?.().catch(() => {}); }
    return li;
  });
  // Put in place only when somebody came or went: taking a row out and back stops its sound.
  if (rows.length !== list.children.length || rows.some((li, i) => list.children[i] !== li)) list.replaceChildren(...rows);
  const stuck = call.stuck.size > 0;
  if (stuck !== wasStuck) say((wasStuck = stuck) ? (call.crowded ? 'A lot of people are on calls right now. Leave and try again in a few minutes.' : 'Someone couldn’t be reached. Leaving and joining again usually helps.') : '', stuck);
  $('call-alone').hidden = all.length > 1;
  $('call-count').textContent = `${all.length} of ${MOST}`;
  const mute = $('call-mute'), words = call.muted ? 'Unmute' : 'Mute';
  if (mute.dataset.is !== words) {
    mute.dataset.is = words;
    mute.setAttribute('aria-pressed', String(call.muted));
    mute.firstElementChild.innerHTML = (call.muted ? MIC_OFF : MIC) + words;
  }
  $('call-said').textContent = spaced(code.code);
}

function over(title, why) {
  left(call?.lost ? 'connection' : 'left');
  drop();
  $('call-over').textContent = title;
  $('call-why').textContent = why;
  say('');
  show('over');
}

async function copy(button, text) {
  try { await navigator.clipboard.writeText(text); } catch (_) { return say('Couldn’t copy. The code is ' + spaced(code.code) + '.', true); }
  const words = button.querySelector('em'), was = words.dataset.was ??= words.textContent;
  words.textContent = 'Copied';
  clearTimeout(button.t);
  button.t = setTimeout(() => (words.textContent = was), 1800);
}

/** What was typed, or said to be no code. */
function typed(text) {
  const found = readCode(text);
  if (!found) say(text.trim() ? 'That code isn’t right, or it has run out. Codes last a day.' : 'Type the code or paste the link your friend sent.', true);
  return found;
}

$('call-start').addEventListener('click', () => enter(readCode(newCode()), 'new'));
$('call-join').addEventListener('submit', (e) => { e.preventDefault(); const found = typed(codeIn.value); if (found) enter(found, 'code'); else { window.uplinkStats?.('site_call_invalid', { route: 'code' }); codeIn.focus(); } });
$('call-enter').addEventListener('click', () => enter(code, 'invite'));
$('call-not').addEventListener('click', () => { tries++; busy = false; doing(''); drop(); say(''); history.replaceState(null, '', location.pathname + location.search); show('start'); });
$('call-mute').addEventListener('click', () => call?.setMuted(!call.muted));
$('call-leave').addEventListener('click', () => over('You left the call', 'It goes on while anyone is in it, and its code lasts a day.'));
$('call-again').addEventListener('click', () => enter(code, 'retry'));
$('call-back').addEventListener('click', () => { codeIn.value = ''; say(''); show('start'); });
$('call-copy-code').addEventListener('click', (e) => copy(e.currentTarget, spaced(code.code)));
$('call-copy-link').addEventListener('click', (e) => copy(e.currentTarget, link()));
if (navigator.share && matchMedia('(pointer: coarse)').matches) {
  const b = $('call-share');
  b.hidden = false;
  b.addEventListener('click', () => navigator.share({ title: 'Join my call on Uplink', url: link() }).catch(() => {}));
}
addEventListener('pagehide', () => { left('pagehide'); if (call?.joined) drop(); });

/** A link with a call in it: the call, ready to join, with who is in it. */
async function invited() {
  if (!/^#call=/i.test(location.hash) || call?.joined || busy) return;
  const found = readCode(location.hash);
  box.querySelector('.cl-card').scrollIntoView({ block: 'center', behavior: 'instant' });
  if (!found) { show('start'); typed(location.hash.slice(6) || '-'); return; }
  show('invited');
  say('');
  $('call-invite').textContent = spaced(found.code);
  $('call-here').textContent = 'Connecting…';
  code = found;
  try { if (await look(found)) paint(); } catch (_) { $('call-here').textContent = 'Who is in it can’t be seen right now. You can still try to join.'; }
}
show('start');
addEventListener('hashchange', invited);
invited();
// Pressed while the page was still loading (its onclick notes that).
if ($('call-start').dataset.early) $('call-start').click();
$('call-start').onclick = null;
// For tool/voicebench/site_call_test.mjs: the call as it stands.
if (local) window.uplinkCall = () => call;
