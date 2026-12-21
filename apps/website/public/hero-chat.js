// The home page's hero: a real space's chat on the Duo's outer screen, drawn as the app draws a chat (the kit in
// site/mock: its header, bubbles and composer), and carried by the SDK (Matt, 2026-12-12: "put a skewed 3d model of
// the duo with a real space ... users should be able to pick a username and chat from the website", then "make sure
// we use the real uplink chat interface on this"). The SDK's own element, /sdk/uplink-chat.js, is in the page out of
// sight: it keeps the visitor's key, connects, holds the roster and runs the automod; this file only draws.
(() => {
  const box = document.getElementById('hero-chat'), engine = document.getElementById('hero-engine');
  if (!box || !engine) return;
  const $ = (id) => document.getElementById(id);
  const list = $('hc-list'), form = $('hc-form'), input = $('hc-input'), sub = $('hc-sub'), note = $('hc-note');
  const join = $('hc-join'), nameIn = $('hc-name'), meBtn = $('hc-me');
  // The page's own automod (site-src/hero-automod), stricter than the space's: no swearing, in what is sent or shown.
  // Without it nothing can be sent, and nothing of anyone's is shown.
  const rules = window.heroAutomod || { fits: () => false, nameFits: () => false };
  const NO_NAME = 'Please choose another username. That one isn’t allowed here.', NO_WORDS = 'That can’t be sent here. No swearing or hateful words, please.';
  const NAME = 'uplink-hero:name', circle = box.dataset.circle || '';
  const HUES = ['coral', 'magenta', 'indigo', 'mint', 'orange', 'blue', 'slate'];
  const says = $('hc-says'), quick = $('hc-quick'), go = $('hc-go'), OWN = 'Write my own';
  let name = '', me = '', chat = null, open = false, waiting = '', said = false;
  try { name = (localStorage.getItem(NAME) || '').trim().slice(0, 32); } catch (_) {}
  if (name && !rules.nameFits(name)) name = '';

  const el = (tag, cls, text) => { const n = document.createElement(tag); if (cls) n.className = cls; if (text != null) n.textContent = text; return n; };
  const hue = (id) => { let h = 0; for (const c of String(id)) h = (h * 31 + c.charCodeAt(0)) >>> 0; return HUES[h % HUES.length]; };
  const initials = (n) => (n.trim().split(/\s+/).map((w) => [...w][0] || '').slice(0, 2).join('') || '?').toUpperCase();
  const say = (text) => { note.textContent = text || ''; note.hidden = !text; };
  // Until a username is chosen the chat can be read, and the card to choose one stands where the composer will.
  const ask = () => {
    join.hidden = !!name;
    quick.hidden = !name || said;
    form.hidden = !name;
    meBtn.hidden = !name;
    meBtn.textContent = name;
    meBtn.title = 'You are ' + name + '. Press to change your username.';
    input.placeholder = open ? 'Message as ' + name : 'Connecting…';
    input.disabled = !open;
  };
  const here = () => { if (chat) { const n = chat.people.length + 1; sub.textContent = (circle ? circle + ' · ' : '') + n + ' here'; } };

  // Ready-made messages (Matt, 2026-12-12: "say something to the world", "Hello, from <Country of IP>."): in the card,
  // one is picked and goes as the visitor joins; for somebody who has a name already, a press sends it.
  const place = window.heroPlace ? window.heroPlace() : null;
  const READY = [place ? 'Hello, from ' + place + '.' : 'Hello, world.', 'First time here. Hi everyone!', 'What do you use Uplink for?'];
  let picked = READY[0];
  const chip = (text, press) => { const b = el('button', 'hc-say', text); b.type = 'button'; b.addEventListener('click', press); return b; };
  const pick = (text) => {
    picked = text;
    for (const b of says.children) b.setAttribute('aria-pressed', String(b.textContent === text));
    go.textContent = text === OWN ? 'Join the chat' : 'Send it live';
  };
  says.append(...[...READY, OWN].map((t) => chip(t, () => { pick(t); if (!nameIn.value.trim()) nameIn.focus({ preventScroll: true }); })));
  quick.append(...READY.map((t) => chip(t, () => speak(t))));
  pick(picked);

  // Says [text], or keeps it until the chat is open.
  async function speak(text) {
    if (!open) { waiting = text; say('Connecting. It goes as soon as you’re in.'); return true; }
    try {
      say('');
      add(await engine.send(text), true);
      said = true; ask();
      return true;
    } catch (err) {
      // The automod's refusal, or the connection's.
      say(String((err && err.message) || err || 'That did not send.'));
      return false;
    }
  }

  // One message, as the app's bubble: yours at the right, anyone else's at the left under their name.
  const rows = new Map();
  let last = null;
  function add(m, fresh) {
    if (!m || m.thread || rows.has(m.id) || !rules.fits(m.text || '')) return;
    const by = m.name && rules.nameFits(m.name) ? m.name : 'Member';
    const mine = m.from === me, near = list.scrollHeight - list.scrollTop - list.clientHeight < 60;
    const row = el('div', 'gm-msg ' + (mine ? 'gm-msg--out' : 'gm-msg--in') + (fresh ? ' is-new' : ''));
    row.dataset.g = 'solo';
    if (!mine && !(last && last.from === m.from && m.at - last.at < 5 * 60000)) {
      const who = el('span', 'hc-who');
      const face = el('span', 'gm-av', initials(by));
      face.dataset.hue = hue(m.from);
      face.style.setProperty('--size', '20px');
      who.append(face, el('b', '', by));
      row.append(who);
    }
    const bubble = el('div', 'gm-bubble', m.text);
    row.append(bubble);
    if (m.held) row.append(el('span', 'hc-held', 'Held for review'));
    list.append(row);
    rows.set(m.id, { row, bubble });
    last = m;
    if (near || mine) list.scrollTop = list.scrollHeight;
  }
  const empty = () => { if (!rows.size && open && name) say('Nobody has written yet. Say hello.'); };

  engine.addEventListener('uplink-ready', () => {
    window.uplinkStats?.('site_demo_ready', { where: 'home', mode: 'chat' });
  }, { once: true });
  engine.addEventListener('uplink-ready', (e) => {
    me = e.detail.id;
    chat = engine.chat;
    open = true;
    list.replaceChildren(); rows.clear(); last = null;
    say('');
    for (const m of chat.messages) add(m, false);
    list.scrollTop = list.scrollHeight;
    here(); ask(); empty();
    if (waiting) { const t = waiting; waiting = ''; speak(t); }
    chat.on((ev) => {
      if (ev.type === 'message') { say(''); add(ev.message, true); }
      else if (ev.type === 'edited') { const r = rows.get(ev.id); if (r && rules.fits(ev.text || '')) r.bubble.textContent = ev.text; else if (r) { r.row.remove(); rows.delete(ev.id); } }
      else if (ev.type === 'deleted') { const r = rows.get(ev.id); if (r) { r.row.remove(); rows.delete(ev.id); } }
      else if (ev.type === 'hello' || ev.type === 'left') here();
      else if (ev.type === 'removed') { open = false; ask(); say(ev.banned ? 'You were banned from this space.' : 'You were removed from this space.'); }
      else if (ev.type === 'closed') { open = false; ask(); sub.textContent = (circle ? circle + ' · ' : '') + 'reconnecting'; }
    });
  });
  engine.addEventListener('uplink-error', () => { open = false; ask(); sub.textContent = (circle ? circle + ' · ' : '') + 'reconnecting'; });

  input.addEventListener('input', () => form.classList.toggle('has-text', input.value.trim() !== ''));
  form.addEventListener('submit', async (e) => {
    e.preventDefault();
    const text = input.value.trim();
    if (!text || !open) return;
    if (!rules.fits(text)) { say(NO_WORDS); return; }
    input.value = ''; form.classList.remove('has-text');
    // Not sent, the words stay to be changed.
    if (!await speak(text)) { input.value = text; form.classList.add('has-text'); }
  });

  join.addEventListener('submit', (e) => {
    e.preventDefault();
    const chosen = nameIn.value.trim().replace(/\s+/g, ' ').slice(0, 32);
    if (!chosen) { nameIn.focus(); return; }
    if (!rules.nameFits(chosen)) { say(NO_NAME); nameIn.focus(); nameIn.select(); return; }
    name = chosen;
    try { localStorage.setItem(NAME, name); } catch (_) {}
    engine.setAttribute('name', name);
    ask(); say('');
    if (picked !== OWN && !said) speak(picked);
    else if (open) input.focus({ preventScroll: true });
  });
  meBtn.addEventListener('click', () => { nameIn.value = name; name = ''; ask(); nameIn.focus(); nameIn.select(); });

  // The phone buzzes and wears its banner until it is used (site/pages.css, .is-calling): a touch or a key ends both for
  // this visit.
  const stage = $('stage');
  const answered = () => stage.classList.remove('is-calling');
  stage.classList.add('is-calling');
  for (const on of ['pointerdown', 'focusin']) box.addEventListener(on, answered, { once: true });

  if (name) engine.setAttribute('name', name);
  const space = box.dataset.space || '';
  if (/^https:\/\/[^/]+\/join\/#[0-9a-f]{64}\./.test(space)) engine.setAttribute('space', space);
  else { sub.textContent = (circle ? circle + ' · ' : '') + 'opening soon'; say('This chat opens soon.'); }
  ask();
})();
