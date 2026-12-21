// Local UI studies. No network, microphone, app data or persistent storage.
'use strict';

const $ = (selector, root = document) => root.querySelector(selector);
const $$ = (selector, root = document) => [...root.querySelectorAll(selector)];
const icon = (name) => `<svg class="icon" aria-hidden="true"><use href="#ic-${name}"></use></svg>`;
for (const el of $$('[data-icon]')) el.outerHTML = icon(el.dataset.icon);
const mock = $('#mock'),
  feed = $('#feed'),
  draft = $('#draft'),
  volume = $('#volume');
const images = ['hero', 'desktop', 'calls'].map((name) => `../../apps/website/public/art/space/${name}.webp`);
const emoji = ['❤️', '🔥', '👏', '😂', '👍', '✨', '🚀'];
const statusColors = { Online: '#49cc76', Away: '#ffc159', 'Do not disturb': '#ff655a', Invisible: '#999ba4' };
const prefersReduced = matchMedia('(prefers-reduced-motion: reduce)');
let style,
  speed = 1,
  filter,
  chats,
  current,
  quote,
  panel,
  playing,
  selected;
let recording, voiceTimer, hoverTimer, dismissTimer, pending, tour, automatic, dragFrame;
const elapsed = (ms) => (style === 'off' ? 0 : ms / speed);
const clock = (s) => Math.floor(s / 60) + ':' + String(s % 60).padStart(2, '0');
const playful = () => style === 'playful';
const ease = () => (playful() ? 'cubic-bezier(.34,1.56,.64,1)' : 'cubic-bezier(.16,1,.3,1)');
function animate(el, frames, ms = 250, easing = ease(), delay = 0) {
  if (!el || style === 'off') return;
  return el.animate(frames, { duration: elapsed(ms), delay: elapsed(delay), easing, fill: 'backwards' });
}
function enter(el, distance = 6, ms = 250, delay = 0) {
  animate(
    el,
    [
      { opacity: 0, transform: `translateY(${distance * (playful() ? 2 : 1)}px) scale(${playful() ? 0.89 : 0.97})` },
      { opacity: 1, transform: 'none' },
    ],
    ms,
    ease(),
    delay,
  );
}
function pop(el, ms = 250) {
  animate(
    el,
    [{ transform: 'scale(.88)' }, { transform: playful() ? 'scale(1.21)' : 'scale(1.1)' }, { transform: 'none' }],
    ms,
    'ease-out',
  );
}

// Read rendered edges before replacing an in-flight animation. Button bounds
// stay put as the selected surface stretches to meet the next label.
function slide(group, immediate = false) {
  const button = $('[aria-pressed=true]', group);
  if (!button?.offsetWidth) return;
  let thumb = $('.segment-thumb', group);
  if (!thumb) {
    thumb = document.createElement('i');
    thumb.className = 'segment-thumb';
    thumb.setAttribute('aria-hidden', 'true');
    group.prepend(thumb);
    immediate = true;
  }
  const left = button.offsetLeft,
    width = button.offsetWidth;
  if (!immediate && thumb.style.left === left + 'px' && thumb.style.width === width + 'px') return;
  const css = getComputedStyle(thumb);
  const x = parseFloat(css.left),
    w = parseFloat(css.width);
  thumb.getAnimations().forEach((a) => a.cancel());
  Object.assign(thumb.style, {
    left: left + 'px',
    width: width + 'px',
    top: button.offsetTop + 'px',
    height: button.offsetHeight + 'px',
  });
  if (immediate) return;
  const extra = Math.min(Math.abs(left + width / 2 - x - w / 2) * 0.38, width * (playful() ? 0.55 : 0.32));
  const middle = Math.max(Math.min(x, left), (x + left - extra) / 2);
  const end = Math.min(Math.max(x + w, left + width), (x + w + left + width + extra) / 2);
  animate(
    thumb,
    [
      { left: x + 'px', width: w + 'px' },
      { left: middle + 'px', width: end - middle + 'px' },
      { left: left + 'px', width: width + 'px' },
    ],
    playful() ? 350 : 285,
    'cubic-bezier(.65,0,.35,1)',
  );
}
const observe = new ResizeObserver((entries) => entries.forEach(({ target }) => slide(target, true)));
for (const group of $$('.segment')) {
  observe.observe(group);
  group.onkeydown = (event) => {
    const buttons = $$('button:enabled', group);
    const delta = { ArrowLeft: -1, ArrowRight: 1 }[event.key];
    if (!delta || !buttons.length) return;
    event.preventDefault();
    const target = buttons[(buttons.indexOf(event.target) + delta + buttons.length) % buttons.length];
    target.focus();
    target.click();
  };
}

document.addEventListener('pointerdown', (e) => {
  if (mock.contains(e.target)) takeOver();
  if (!e.target.closest('.popover') && !panel?.contains(e.target)) closePanel();
  if (!e.target.closest('.anchor')) hideActions();
  if (!e.target.closest('#library,#browse')) library(false);
});
document.addEventListener('keydown', (e) => {
  if (mock.contains(e.target)) takeOver();
  if (e.key !== 'Escape') return;
  stop();
  if ($('#library').classList.contains('open')) {
    library(false);
    $('#browse').focus();
  } else if (!$('#lightbox').hidden) zoomOut();
  else if (panel) {
    panel.focus();
    closePanel();
  } else if ($('.actions')) hideActions();
  else if (recording) endRecording();
  else if (quote) reply();
  else $('#call').hidden = true;
});
function setVolume(value) {
  volume.value = Math.round(value);
  $('#level').textContent = volume.value + '%';
  volume.style.setProperty('--fill', volume.value + '%');
}
function playSlider() {
  if (!elapsed(440)) {
    current.volume = 84;
    return setVolume(84);
  }
  const start = performance.now();
  volume.classList.add('held');
  function tick(now) {
    const t = Math.min(1, Math.max(0, (now - start) / elapsed(440)));
    current.volume = Math.round(60 + 24 * t);
    setVolume(current.volume);
    if (t < 1) dragFrame = requestAnimationFrame(tick);
    else volume.classList.remove('held');
  }
  dragFrame = requestAnimationFrame(tick);
}

// Sample messages and preferences live only for this preview.
function seed() {
  return [
    [
      'Orbit Club',
      'Theo · Can you send the full-res one?',
      '2:18 PM',
      0,
      '',
      1,
      [
        { from: 1, text: 'How’s the new wallpaper?', time: '2:14 PM' },
        { from: 1, photo: 0, counts: [3, 2] },
        { text: 'That glow is perfect ✨' },
        { from: 3, time: '2:18 PM', text: 'Can you send the full-res one?' },
      ],
    ],
    ['Maya Chen', 'Just sent you the files!', '2:04 PM', 2, '#ee96cc', null, [{ from: 1, text: 'Just sent you the files!' }]],
    ['Night Owls', 'Nina · What night works best?', '1:38 PM', 3, '', 2, [{ from: 4, poll: true }]],
    ['Theo Park', 'Voice message', '12:45 PM', 0, '#8abfff', null, [{ from: 3, voice: 8 }]],
    ['Nina Patel', 'See you at 4 ☕', '11:02 AM', 0, '#ffc159', null, [{ from: 4, text: 'See you at 4 ☕' }]],
    ['Alex Reed', 'Looks good to me!', 'Yesterday', 0, '#7bd6cc', null, [{ from: 5, text: 'Looks good to me!' }]],
  ].map(([name, snippet, time, unread, color, photo, messages], i) => ({
    name,
    snippet,
    time,
    unread,
    color,
    photo,
    messages,
    i,
    alerts: true,
    pinned: false,
    volume: 60,
  }));
}
function avatar(person, online = false) {
  const content = person.color
    ? person.name
        .split(' ')
        .map((n) => n[0])
        .join('')
    : `<img alt="" src="${images[person.photo]}">`;
  return `<span class="avatar" style="color:${person.color};background:${person.color}2b">${content}${online ? '<i class="dot"></i>' : ''}</span>`;
}
function renderList(immediate = false) {
  const list = $('#chats');
  list.replaceChildren();
  for (const c of [...chats].sort((a, b) => Number(b.pinned) - Number(a.pinned))) {
    if (!c.name.toLowerCase().includes($('#search').value.toLowerCase())) continue;
    if ((filter === 'unread' && !c.unread) || (filter === 'group' && c.color)) continue;
    const b = document.createElement('button');
    b.className = 'chat';
    b.setAttribute('aria-current', c === current);
    b.innerHTML =
      avatar(c) +
      `<span class="summary"><span>${c.name} ${c.pinned ? icon('pin') : ''}<time>${c.time}</time></span>
      <span><small></small>${c.unread ? '<b class="unread">' + c.unread + '</b>' : ''}</span></span>`;
    $('small', b).textContent = c.snippet;
    b.onclick = () => switchChat(c);
    list.append(b);
  }
  if (!list.childElementCount)
    list.innerHTML = '<div class="quiet">' + (filter === 'unread' ? 'All caught up' : 'No matching chats') + '</div>';
  for (const b of $$('#filters button')) b.setAttribute('aria-pressed', b.value === filter);
  slide($('#filters'), immediate);
  $('#mark').disabled = !chats.some((c) => c.unread);
}
function applyFilter(value) {
  inspect('filter');
  filter = value;
  renderList();
  $('#chats').scrollTop = 0;
  $$('.chat').forEach((b, i) => enter(b, 4, 250, i * 25));
}
function markRead() {
  inspect('read');
  chats.forEach((c) => (c.unread = 0));
  $('#mark').disabled = true;
  $$('.unread').forEach((e, i) => {
    const a = animate(e, [{ transform: 'scale(1)' }, { transform: 'scale(.4)', opacity: 0 }], 150, 'ease-in', i * 28);
    if (a) a.onfinish = () => e.remove();
    else e.remove();
  });
  if (filter === 'unread') renderList();
}
function switchChat(chat) {
  inspect('chat');
  closePanel();
  endRecording();
  stopVoice();
  current = chat;
  current.unread = 0;
  mock.classList.remove('show-inbox');
  renderList();
  renderThread();
  enter($('#messages'));
  pop($('#contact .avatar'));
}
function setStatus(name) {
  $('#presence').textContent = name;
  $('#profile .dot').style.background = statusColors[name];
  for (const b of $$('#statuses button')) b.setAttribute('aria-pressed', b.value === name);
  pop($('#profile .dot'));
}
const panelIds = { attach: 'photos', smile: 'emoji', settings: 'preferences', profile: 'statuses' };
function closePanel() {
  if (!panel) return;
  $('#' + panelIds[panel.id]).hidden = true;
  panel.setAttribute('aria-expanded', false);
  panel = null;
}
function togglePanel(button) {
  const closing = panel === button;
  closePanel();
  hideActions();
  if (closing) return;
  panel = button;
  const box = $('#' + panelIds[button.id]);
  button.setAttribute('aria-expanded', true);
  box.hidden = false;
  inspect({ profile: 'status', settings: 'settings' }[button.id] || 'attach');
  enter(box, button.id === 'settings' ? -5 : 6);
  $$('button', box).forEach((b, i) => enter(b, 4, 150, i * 30));
}
function toggleSetting(key) {
  inspect('settings');
  const b = $('[data-flag=' + key + ']');
  current[key] = !current[key];
  b.setAttribute('aria-checked', current[key]);
  const thumb = $('.switch', b);
  thumb.classList.remove('stretch');
  void thumb.offsetWidth;
  if (style !== 'off') thumb.classList.add('stretch');
  renderList();
}
function hideActions() {
  clearTimeout(hoverTimer);
  clearTimeout(dismissTimer);
  $('.actions')?.remove();
}
function actions(anchor, message) {
  hideActions();
  inspect('actions');
  const bar = document.createElement('div');
  bar.className = 'actions';
  bar.innerHTML =
    emoji
      .slice(0, 4)
      .map((e) => '<button>' + e + '</button>')
      .join('') +
    '<button aria-label="Reply">' +
    icon('reply') +
    '</button>';
  $$('button', bar).forEach(
    (b, i) =>
      (b.onclick = () => {
        hideActions();
        if (i === 4) reply(message, true);
        else react(anchor, message, i);
      }),
  );
  anchor.append(bar);
  if (bar.getBoundingClientRect().top < feed.getBoundingClientRect().top) bar.classList.add('flip');
  const r = bar.getBoundingClientRect(),
    box = feed.getBoundingClientRect();
  bar.style.translate = Math.min(0, box.right - r.right - 3) + Math.max(0, box.left - r.left + 3) + 'px';
  enter(bar, 5, 150);
}
function react(anchor, m, i) {
  inspect('react');
  m.mine ??= new Set();
  m.counts ??= [];
  const active = m.mine.has(i);
  if (active) m.mine.delete(i);
  else m.mine.add(i);
  m.counts[i] = (m.counts[i] || 0) + (active ? -1 : 1);
  reactions(anchor, m);
  const b = $('[data-emoji="' + i + '"]', anchor);
  pop(b);
  if (b) enter($('b', b), active ? -5 : 5, 190);
}
function reactions(anchor, m) {
  $('.reactions', anchor)?.remove();
  if (!m.counts?.some(Boolean)) return;
  const row = document.createElement('div');
  row.className = 'reactions';
  m.counts.forEach((n, i) => {
    if (!n) return;
    const b = document.createElement('button');
    b.className = 'reaction';
    b.dataset.emoji = i;
    b.setAttribute('aria-pressed', !!m.mine?.has(i));
    b.innerHTML = emoji[i] + '<b>' + n + '</b>';
    b.onclick = () => react(anchor, m, i);
    row.append(b);
  });
  const more = document.createElement('button');
  more.className = 'more';
  more.setAttribute('aria-label', 'More reactions');
  more.innerHTML = icon('plus');
  more.onclick = () => actions(anchor, m);
  row.append(more);
  anchor.append(row);
}
const describe = (m) => m.text || (m.voice ? 'Voice message' : m.poll ? 'Poll' : 'Photo');
function reply(m, focus = false) {
  quote = m;
  $('#quote').hidden = !m;
  if (!m) return;
  inspect('reply');
  $('#quote span').textContent = describe(m);
  enter($('#quote'), 6, 220);
  if (focus) draft.focus();
  feed.scrollTop = feed.scrollHeight;
}
let source;
function zoom(img) {
  inspect('photo');
  source = img;
  const box = $('#lightbox'),
    target = $('img', box);
  target.src = img.src;
  box.hidden = false;
  const a = img.getBoundingClientRect(),
    b = target.getBoundingClientRect();
  animate(
    target,
    [
      {
        transform: `translate(${a.left - b.left + (a.width - b.width) / 2}px,${a.top - b.top + (a.height - b.height) / 2}px) scale(${a.width / (b.width || 1)})`,
      },
      { transform: 'none' },
    ],
    250,
    'ease-out',
  );
  box.focus({ preventScroll: true });
}
function zoomOut() {
  $('#lightbox').hidden = true;
  source?.parentElement?.focus({ preventScroll: true });
  source = null;
}
function poll(anchor, m) {
  anchor.innerHTML =
    '<div class="poll"><strong>What night works best?</strong><button>Friday</button><button>Saturday</button><button>Sunday</button><small></small></div>';
  const buttons = $$('button', anchor);
  function display() {
    const total = m.choice == null ? 3 : 4;
    buttons.forEach((b, i) => {
      const count = [2, 1, 0][i] + Number(i === m.choice);
      b.setAttribute('aria-pressed', i === m.choice);
      b.style.setProperty('--part', (100 * count) / total + '%');
      b.textContent = ['Friday', 'Saturday', 'Sunday'][i] + ' · ' + count;
    });
    $('small', anchor).textContent = total + ' votes';
  }
  buttons.forEach(
    (b, i) =>
      (b.onclick = () => {
        inspect('poll');
        m.choice = m.choice === i ? null : i;
        display();
        pop($('small', anchor));
      }),
  );
  display();
}
function receipt(b) {
  inspect('ticks');
  animate($('.icon', b), [{ clipPath: 'inset(0 55% 0 0)' }, { clipPath: 'inset(0)' }], 250, 'ease-out');
}

const wave = () =>
  Array.from(
    { length: 70 },
    (_, i) => '<i style="height:' + (20 + Math.abs(Math.sin(i * 1.7) * Math.cos(i * 0.26)) * 80) + '%"></i>',
  ).join('');
function meter(el) {
  $$('.wave i', el).forEach((bar, i) => {
    if (style !== 'off')
      bar.animate([{ transform: 'scaleY(.4)' }, { transform: 'scaleY(1.1)' }], {
        duration: elapsed(240 + (i % 5) * 45),
        delay: i * 7,
        iterations: Infinity,
        direction: 'alternate',
      });
  });
}
function endRecording() {
  clearInterval(recording);
  recording = null;
  $('#recorder').hidden = true;
  $('#recorder')
    .getAnimations({ subtree: true })
    .forEach((a) => a.cancel());
}
function record() {
  inspect('record');
  stopVoice();
  closePanel();
  const recorder = $('#recorder'),
    start = Date.now();
  recorder.hidden = false;
  $('#clock').textContent = '0:00';
  recording = setInterval(() => ($('#clock').textContent = clock(Math.floor((Date.now() - start) / 1000))), 500);
  enter(recorder);
  meter(recorder);
}
function stopVoice() {
  clearTimeout(voiceTimer);
  if (!playing) return;
  playing.classList.remove('playing');
  playing.getAnimations({ subtree: true }).forEach((a) => a.cancel());
  $('.icon', playing).outerHTML = icon('play');
  playing = null;
}
function append(m) {
  const row = document.createElement('div'),
    anchor = document.createElement('div');
  row.className = 'message' + (!m.from ? ' mine' : !m.time && m.photo != null ? ' follow' : '');
  anchor.className = 'anchor';
  if (m.from && !row.classList.contains('follow')) {
    row.innerHTML = avatar(chats[m.from]);
    anchor.innerHTML = '<div class="meta">' + chats[m.from].name + '<time>' + (m.time || current.time) + '</time></div>';
  }
  row.append(anchor);
  $('#messages').append(row);
  if (m.poll) {
    poll(anchor, m);
    return;
  }
  const b = document.createElement('button');
  b.className = 'bubble';
  b.textContent = m.text || '';
  anchor.append(b);
  if (m.photo != null) {
    b.classList.add('photo');
    b.innerHTML = '<img src="' + images[m.photo] + '" alt="Space wallpaper">';
    b.onclick = () => zoom($('img', b));
  } else if (m.voice) {
    b.classList.add('voice');
    b.innerHTML = icon('play') + '<span class="wave">' + wave() + '</span>' + clock(m.voice);
    b.onclick = () => {
      const was = playing === b;
      stopVoice();
      if (was) return;
      playing = b;
      b.classList.add('playing');
      $('.icon', b).outerHTML = icon('circle-stop');
      meter(b);
      voiceTimer = setTimeout(stopVoice, m.voice * 1000);
    };
  } else b.onclick = () => actions(anchor, m);
  if (m.reply) {
    const block = document.createElement('blockquote');
    block.textContent = m.reply;
    b.prepend(block);
  }
  if (!m.from) {
    const tick = document.createElement('button');
    tick.className = 'receipt';
    tick.innerHTML = 'Delivered' + icon('check-check');
    tick.onclick = () => receipt(tick);
    anchor.append(tick);
  }
  reactions(anchor, m);
  anchor.onpointerenter = (e) => {
    if (e.pointerType !== 'mouse' || automatic) return;
    clearTimeout(dismissTimer);
    clearTimeout(hoverTimer);
    hoverTimer = setTimeout(() => actions(anchor, m), 500);
  };
  anchor.onpointerleave = () => {
    clearTimeout(hoverTimer);
    if ($('.actions', anchor)) dismissTimer = setTimeout(hideActions, 180);
  };
  return anchor;
}
function syncDraft(move = true) {
  const sending = !!draft.value.trim(),
    b = $('#submit');
  if (move) inspect('compose');
  if (b.firstChild && b.classList.contains('send') === sending) return;
  b.classList.toggle('send', sending);
  b.innerHTML = icon(sending ? 'arrow-up' : 'mic');
  b.setAttribute('aria-label', sending ? 'Send message' : 'Record voice note');
  if (move) pop($('.icon', b), 220);
}
function renderThread() {
  hideActions();
  reply();
  $('#contact').innerHTML =
    avatar(current, true) +
    '<div>' +
    current.name +
    '<small>' +
    (current.color ? 'Online' : '4 members · 3 online') +
    '</small></div>';
  for (const b of $$('[data-flag]')) b.setAttribute('aria-checked', current[b.dataset.flag]);
  setVolume(current.volume);
  draft.placeholder = 'Message ' + current.name;
  draft.value = '';
  syncDraft(false);
  $('#messages').replaceChildren();
  current.messages.forEach(append);
  feed.scrollTop = feed.scrollHeight;
}
function send(m) {
  inspect('send');
  closePanel();
  endRecording();
  if (quote) m.reply = describe(quote);
  const before = $('.message:last-child').getBoundingClientRect().top;
  reply();
  current.messages.push(m);
  const a = append(m);
  current.snippet = 'You · ' + describe(m);
  draft.value = '';
  syncDraft(false);
  renderList();
  feed.scrollTop = feed.scrollHeight;
  const last = a.parentElement.previousElementSibling;
  const dy = before - last.getBoundingClientRect().top;
  if (dy)
    for (const e of $$('.message:not(:last-child)')) animate(e, [{ transform: 'translateY(' + dy + 'px)' }, { transform: 'none' }]);
  enter(a, 13);
  const tick = $('.receipt .icon', a);
  animate(tick, [{ clipPath: 'inset(0 55% 0 0)' }, { clipPath: 'inset(0)' }], 250, 'ease-out', 250);
}
function setMuted(muted) {
  inspect('mute');
  $('#mute').setAttribute('aria-pressed', muted);
  $('#mute').innerHTML = icon(muted ? 'mic-off' : 'mic');
  $('#callLabel').textContent = muted ? 'Mic muted' : 'Voice call';
  pop($('#mute .icon'));
  enter($('#callLabel'), 3, 150);
}
function startCall() {
  $('#call').hidden = false;
  setMuted(false);
  enter($('#call'), -6);
}
function resetScene() {
  closePanel();
  hideActions();
  stopVoice();
  endRecording();
  $('#lightbox').hidden = $('#call').hidden = true;
  source = null;
  $('.search').classList.remove('preview-focus');
  mock.classList.remove('show-inbox');
  filter = 'all';
  $('#search').value = '';
  $('#chats').scrollTop = 0;
  chats = seed();
  current = chats[0];
  setStatus('Online');
  renderList(true);
  renderThread();
}

// Controls use the same handlers during direct interaction and replay.
const examples = [
  [
    'Controls',
    'segment',
    'list-filter',
    'Segment selection',
    285,
    'Switch between All and Groups. Reverse direction mid-slide to see the selection stretch and catch up.',
    () => applyFilter('group'),
  ],
  [
    'Controls',
    'focus',
    'search',
    'Field focus',
    150,
    'Click Search or use Tab. The outline highlights the field while the text stays in place.',
    () => {
      $('.search').classList.add('preview-focus');
    },
  ],
  [
    'Controls',
    'slider',
    'audio-lines',
    'Slider feedback',
    440,
    'Drag the volume thumb or use the arrow keys. The thumb grows under pressure and settles on release.',
    playSlider,
  ],
  [
    'Messages',
    'send',
    'send',
    'Send message',
    250,
    'Type a message and press Enter. The bubble lifts out of the composer.',
    () => send({ text: 'Sending it now!' }),
  ],
  [
    'Messages',
    'ticks',
    'check-check',
    'Delivery ticks',
    250,
    'Click Delivered to see the second check draw in as the message lands.',
    () => receipt($('.receipt')),
  ],
  [
    'Messages',
    'actions',
    'hand',
    'Quick actions',
    150,
    'Hover over a bubble for half a second or tap it to reveal quick actions.',
    () => $('.message:last-child .bubble').click(),
  ],
  [
    'Messages',
    'react',
    'smile',
    'Reaction pop',
    250,
    'Tap an emoji below the photo to add or remove a reaction.',
    () => $('.reaction').click(),
  ],
  [
    'Messages',
    'reply',
    'reply',
    'Reply preview',
    220,
    'Choose Reply in quick actions. The preview rises above the composer.',
    () => reply(current.messages.at(-1)),
  ],
  [
    'Messages',
    'photo',
    'image',
    'Photo zoom',
    250,
    'Tap the wallpaper to enlarge it. Tap again or press Escape to close.',
    () => $('.photo').click(),
  ],
  [
    'Messages',
    'poll',
    'chart-column',
    'Poll vote',
    250,
    'Vote in Night Owls. Each bar adjusts to the new total.',
    () => $('.poll button').click(),
  ],
  [
    'Composer',
    'compose',
    'arrow-up',
    'Send button',
    220,
    'Type a few words and clear them to swap the microphone and send button.',
    () => {
      draft.value = 'I’ll send both sizes';
      syncDraft();
    },
  ],
  [
    'Composer',
    'attach',
    'plus',
    'Attachment tray',
    250,
    'Tap + or the smiley to unfold a row of photos or emoji, then pick one.',
    () => togglePanel($('#attach')),
  ],
  [
    'Composer',
    'record',
    'audio-lines',
    'Voice note',
    250,
    'Tap the microphone in an empty composer for a simulated recording. No audio is captured.',
    record,
  ],
  [
    'Inbox',
    'filter',
    'list-filter',
    'Chat filters',
    250,
    'Switch filters to bring matching chats into view in sequence.',
    () => applyFilter('unread'),
  ],
  [
    'Inbox',
    'chat',
    'message-circle',
    'Switch chats',
    250,
    'Select a conversation. The new thread eases into place as its avatar responds.',
    () => switchChat(chats[1]),
  ],
  [
    'Inbox',
    'read',
    'circle-check',
    'Mark all read',
    150,
    'Use the double check beside Messages to clear unread counts one by one.',
    markRead,
  ],
  [
    'Inbox',
    'status',
    'user-round',
    'Profile status',
    250,
    'Open your profile at the foot of the inbox and pick a new status.',
    () => togglePanel($('#profile')),
  ],
  [
    'Calls & settings',
    'mute',
    'mic-off',
    'Mute microphone',
    250,
    'Start a mock call with the phone icon and toggle the mic to swap its icon and label.',
    () => setMuted(true),
  ],
  [
    'Calls & settings',
    'settings',
    'settings',
    'Settings switch',
    250,
    'Toggle notifications or pin the chat. The thumb stretches slightly and settles into place.',
    () => toggleSetting('alerts'),
  ],
].map(([group, id, symbol, name, ms, hint, play]) => ({ group, id, symbol, name, ms, hint, play }));

function duration(study) {
  return study.id === 'segment' && playful() ? 350 : study.ms;
}
function inspect(id) {
  if (automatic && selected?.id !== id) return;
  selected = examples.find((item) => item.id === id);
  for (const b of $$('.example')) b.setAttribute('aria-current', b.dataset.demo === id);
  if (tour) $('.example[aria-current=true]').scrollIntoView({ block: 'nearest' });
  $('#selected').textContent = selected.name;
  $('#hint').textContent = selected.hint;
  const ms = elapsed(duration(selected));
  const spring = playful() && !['segment', 'ticks', 'slider', 'focus', 'poll', 'photo'].includes(id);
  const label = id === 'segment' ? 'Ease in-out' : id === 'slider' ? 'Linear' : spring ? 'Spring' : 'Ease out';
  $('#timing').textContent = ms ? Math.round(ms) + ' ms · ' + label : 'Motion off';
  const curve = $('#curve'),
    point = $('#point');
  curve.setAttribute(
    'd',
    !ms
      ? 'M3 37V5H63'
      : id === 'segment'
        ? 'M3 37C42 37 24 5 63 5'
        : id === 'slider'
          ? 'M3 37L63 5'
          : spring
            ? 'M3 37C23 -13 41 5 63 5'
            : 'M3 37C13 5 21 5 63 5',
  );
  point.getAnimations().forEach((a) => a.cancel());
  if (ms) {
    const length = curve.getTotalLength();
    point.animate(
      Array.from({ length: 31 }, (_, i) => {
        const { x, y } = curve.getPointAtLength((i * length) / 30);
        return { transform: 'translate(' + (x - 63) + 'px,' + (y - 5) + 'px)', offset: Math.min(1, Math.max(0, (x - 3) / 60)) };
      }),
      { duration: ms },
    );
  }
}
function takeOver() {
  if (automatic) stop();
  cancelAnimationFrame(dragFrame);
  volume.classList.remove('held');
  $('.search').classList.remove('preview-focus');
}
function stop() {
  clearTimeout(pending);
  automatic = tour = false;
  cancelAnimationFrame(dragFrame);
  volume.classList.remove('held');
  $('#tour').innerHTML = icon('play') + 'Play all';
  $('#tour').setAttribute('aria-label', 'Play all interactions');
}
function play(study, sequence = false) {
  stop();
  resetScene();
  tour = sequence;
  if (tour) {
    $('#tour').innerHTML = icon('circle-stop') + 'Stop';
    $('#tour').setAttribute('aria-label', 'Stop playback');
  }
  $('#notice').textContent = '';
  inspect(study.id);
  automatic = true;
  const id = study.id;
  if (study.group === 'Inbox' || ['focus', 'segment'].includes(id)) {
    mock.classList.add('show-inbox');
    slide($('#filters'), true);
  }
  if (id === 'poll') switchChat(chats[2]);
  if (id === 'mute') startCall();
  if (['settings', 'slider'].includes(id)) togglePanel($('#settings'));
  if (id === 'send') {
    draft.value = 'Sending it now!';
    syncDraft(false);
  }
  const prep = ['mute', 'poll', 'settings'].includes(id) ? 450 : id === 'slider' ? 300 : 180;
  pending = setTimeout(
    () => {
      study.play();
      if (!tour) {
        automatic = false;
        return;
      }
      const next = examples[examples.indexOf(study) + 1];
      pending = setTimeout(
        () => {
          if (next) play(next, true);
          else {
            stop();
            $('#notice').textContent = 'All interactions played';
          }
        },
        1350 + elapsed(id === 'ticks' ? 500 : duration(study)),
      );
    },
    prep + elapsed(prep / 2),
  );
}
function tune(nextStyle, nextSpeed) {
  style = nextStyle;
  speed = nextSpeed;
  document.documentElement.dataset.style = style;
  document.documentElement.style.setProperty('--ratio', style === 'off' ? 0 : 1 / speed);
  for (const b of $$('#styles button')) b.setAttribute('aria-pressed', b.value === style);
  for (const b of $$('#speeds button')) {
    b.setAttribute('aria-pressed', +b.value === speed);
    b.disabled = style === 'off';
  }
  if (style === 'off') {
    document.getAnimations().forEach((a) => a.cancel());
    cancelAnimationFrame(dragFrame);
    volume.classList.remove('held');
  }
  slide($('#styles'));
  slide($('#speeds'));
  $('.example[data-demo=segment] .runtime').textContent = (playful() ? 350 : 285) + 'ms';
  if (!selected) return;
  if (automatic) play(selected, tour);
  else inspect(selected.id);
}
function library(open) {
  $('#library').classList.toggle('open', open);
  $('#browse').setAttribute('aria-expanded', open);
  if (open) {
    enter($('#library'));
    $('#close').focus();
  }
}
for (const ex of examples) {
  if ($('#list').lastElementChild?.dataset.group !== ex.group) $('#list').insertAdjacentHTML('beforeend', '<h3>' + ex.group + '</h3>');
  const button = document.createElement('button');
  button.className = 'example';
  button.dataset.group = ex.group;
  button.dataset.demo = ex.id;
  button.innerHTML =
    icon(ex.symbol) + ex.name + '<span class="runtime">' + ex.ms + 'ms</span><span class="play">' + icon('play') + '</span>';
  button.onclick = () => {
    library(false);
    play(ex);
  };
  $('#list').append(button);
}
$('#count').textContent = examples.length;
$('#tour').onclick = () => (tour ? stop() : play(examples[0], true));
$('#replay').onclick = () => play(selected);
$('#reset').onclick = () => {
  stop();
  library(false);
  resetScene();
  $('#list').scrollTop = 0;
  inspect('send');
  $('#notice').textContent = 'Preview reset';
};
$('#browse').onclick = () => library(true);
$('#close').onclick = () => library(false);
for (const b of $$('#styles button')) b.onclick = () => tune(b.value, speed);
for (const b of $$('#speeds button')) b.onclick = () => tune(style, +b.value);
for (const b of $$('#filters button')) b.onclick = () => applyFilter(b.value);
for (const b of $$('[data-flag]')) b.onclick = () => toggleSetting(b.dataset.flag);
for (const id of Object.keys(panelIds)) {
  const b = $('#' + id);
  b.onclick = () => togglePanel(b);
}
for (const [name, color] of Object.entries(statusColors)) {
  const b = document.createElement('button');
  b.value = name;
  b.innerHTML = '<i style="background:' + color + '"></i>' + name;
  b.onclick = () => {
    setStatus(name);
    closePanel();
  };
  $('#statuses').append(b);
}
for (const [i, url] of images.entries()) {
  const b = document.createElement('button');
  b.innerHTML = '<img alt="Attach wallpaper ' + (i + 1) + '" src="' + url + '">';
  b.onclick = () => send({ photo: i });
  $('#photos').append(b);
}
for (const symbol of emoji) {
  const b = document.createElement('button');
  b.textContent = symbol;
  b.onclick = () => {
    draft.setRangeText(symbol, draft.selectionStart, draft.selectionEnd, 'end');
    syncDraft();
    closePanel();
    draft.focus();
  };
  $('#emoji').append(b);
}
volume.oninput = () => {
  current.volume = +volume.value;
  setVolume(current.volume);
  inspect('slider');
};
$('#mark').onclick = markRead;
$('#search').oninput = () => renderList();
$('#search').onfocus = () => inspect('focus');
$('#back').onclick = () => {
  closePanel();
  mock.classList.add('show-inbox');
  slide($('#filters'), true);
  enter($('.inbox'));
};
$('#submit').onclick = () => (draft.value.trim() ? send({ text: draft.value.trim() }) : record());
draft.oninput = () => syncDraft();
draft.onkeydown = (e) => {
  if (e.key === 'Enter' && !e.isComposing && draft.value.trim()) send({ text: draft.value.trim() });
};
$('#cancelReply').onclick = () => reply();
$('#lightbox').onclick = zoomOut;
$('#recorder .wave').innerHTML = wave();
$('#discard').onclick = endRecording;
$('#sendVoice').onclick = () => send({ voice: Math.max(1, +$('#clock').textContent.split(':')[1]) });
$('#phone').onclick = () => ($('#call').hidden ? startCall() : ($('#call').hidden = true));
$('#leave').onclick = () => ($('#call').hidden = true);
$('#mute').onclick = () => setMuted($('#mute').getAttribute('aria-pressed') !== 'true');
prefersReduced.onchange = (e) => tune(e.matches ? 'off' : 'subtle', speed);
tune(prefersReduced.matches ? 'off' : 'subtle', 1);
stop();
resetScene();
inspect('send');
document.fonts.ready.then(() => {
  for (const group of $$('.segment')) slide(group, true);
  feed.scrollTop = feed.scrollHeight;
});
