// Read along: the chapter open is read aloud, the line being read is marked and kept in view, the next chapter follows
// on, and where you are listening is kept in this browser (localStorage), so a reload picks up at the same second.
(function () {
  var KEY = 'uplink-book-listen';
  var data = JSON.parse(document.getElementById('listen-data').textContent);
  var R = window.bookReader; if (!R) return;
  var $ = function (id) { return document.getElementById(id); };
  var audio = $('pl-audio'), player = $('player'), btn = $('listen');
  var store = { get: function () { try { return JSON.parse(localStorage.getItem(KEY)) || null; } catch (e) { return null; } },
                set: function (v) { try { localStorage.setItem(KEY, JSON.stringify(v)); } catch (e) {} } };
  var st = store.get() || {};
  var ch = null, lines = [], mark = -1, lastUserScroll = 0, speeds = [1, 1.25, 1.5, 1.75, 2, 0.8], sp = speeds.indexOf(st.speed || 1);
  if (sp < 0) sp = 0;

  var norm = function (t) { return (t || '').toLowerCase().replace(/[^a-z0-9]+/g, ''); };
  // Each line read, matched to the element of the page that holds it, in order.
  function map(id) {
    var d = data[id]; var sec = $(id); lines = [];
    if (!d || !sec) return;
    var els = Array.prototype.slice.call(sec.querySelectorAll('h1, h2, h3, p, li, tr')).filter(function (e) {
      return !e.closest('pre, .meta, .crumb, .outline, .footnotes') && !(e.tagName === 'TR' && e.querySelector('th'));
    });
    var texts = els.map(function (e) { return norm(e.textContent); });
    var j = 0;
    for (var i = 0; i < d.t.length; i++) {
      var k = d.k[i], found = -1;
      for (var n = j; n < Math.min(els.length, j + 12) && found < 0; n++) {
        if ((k[0] && texts[n].indexOf(k[0].slice(0, 24)) >= 0) || (k[1] && k[1].length > 3 && texts[n].indexOf(k[1].slice(0, 24)) >= 0)) found = n;
      }
      if (found >= 0) j = found;
      lines.push({ t: d.t[i], el: els[found >= 0 ? found : Math.min(j, els.length - 1)] });
    }
  }
  function fmt(s) { s = Math.max(0, Math.floor(s || 0)); var m = Math.floor(s / 60); return m + ':' + ('0' + (s % 60)).slice(-2); }
  function ui() {
    var on = !audio.paused;
    player.classList.toggle('playing', on);
    btn.setAttribute('aria-pressed', String(!player.hidden));
    $('pl-play').setAttribute('aria-label', on ? 'Pause' : 'Play');
    var dur = audio.duration || 0;
    $('pl-fill').style.width = dur ? (audio.currentTime / dur * 100) + '%' : '0';
    $('pl-time').textContent = fmt(audio.currentTime) + (dur ? ' / ' + fmt(dur) : '');
    $('pl-speed').textContent = speeds[sp] + '×';
  }
  function load(id, at, play) {
    var d = data[id]; if (!d) return false;
    if (ch !== id) {
      setMark(-1); ch = id; audio.src = d.src; map(id);
      $('pl-title').textContent = $(id).dataset.title;
    }
    audio.playbackRate = speeds[sp];
    pending = at || null;
    var go = function () { if (at) audio.currentTime = at; audio.playbackRate = speeds[sp]; if (play) audio.play().catch(function () { ui(); }); ui(); };
    if (audio.readyState >= 1) go(); else { audio.preload = 'metadata'; audio.addEventListener('loadedmetadata', go, { once: true }); audio.load(); }
    return true;
  }
  function setMark(i) {
    if (i === mark) return;
    document.querySelectorAll('.reading').forEach(function (e) { e.classList.remove('reading'); });
    mark = i;
    if (i < 0 || !lines[i]) return;
    var el = lines[i].el; el.classList.add('reading');
    if (Date.now() - lastUserScroll > 6000 && !audio.paused) {
      var r = el.getBoundingClientRect();
      if (r.top < 80 || r.bottom > innerHeight - 110) el.scrollIntoView({ block: 'center', behavior: 'smooth' });
    }
  }
  // Until a reload's place has been reached (the seek waits for the audio), that place is what is kept, not 0.
  var pending = null;
  function at() { return pending != null ? pending : audio.currentTime; }
  function save() { if (ch) store.set({ ch: ch, t: Math.round(at() * 10) / 10, on: !player.hidden, speed: speeds[sp] }); }
  function next(id) {
    var secs = Array.prototype.slice.call(document.querySelectorAll('.chapter')).map(function (c) { return c.id; });
    for (var i = secs.indexOf(id) + 1; i < secs.length; i++) if (data[secs[i]]) return secs[i];
    return null;
  }

  audio.addEventListener('seeked', function () { pending = null; });
  audio.addEventListener('playing', function () { if (pending != null && Math.abs(audio.currentTime - pending) < 2) pending = null; });
  audio.addEventListener('timeupdate', function () {
    var t = audio.currentTime, i = -1;
    for (var n = 0; n < lines.length && lines[n].t <= t + 0.05; n++) i = n;
    setMark(i); ui();
    if (!save.t) save.t = setTimeout(function () { save.t = null; save(); }, 1000);
  });
  audio.addEventListener('play', ui); audio.addEventListener('pause', function () { ui(); save(); });
  audio.addEventListener('ended', function () {
    var n = next(ch); if (!n) { ui(); return; }
    R.show(n); load(n, 0, true); save();
  });
  addEventListener('wheel', function () { lastUserScroll = Date.now(); }, { passive: true });
  addEventListener('touchmove', function () { lastUserScroll = Date.now(); }, { passive: true });

  function open(play) {
    player.hidden = false; document.body.classList.add('listening');
    var cur = R.current();
    var id = data[cur] ? cur : (st.ch && data[st.ch] ? st.ch : next('cover'));
    if (id !== cur) R.show(id);
    load(id, st.ch === id ? st.t : 0, play); save();
  }
  btn.onclick = function () {
    if (player.hidden) open(true);
    else if (audio.paused) audio.play(); else audio.pause();
  };
  $('pl-play').onclick = function () {
    var cur = R.current();
    if (data[cur] && cur !== ch) { load(cur, 0, true); return; }
    if (audio.paused) audio.play().catch(function () {}); else audio.pause();
  };
  $('pl-back').onclick = function () { audio.currentTime = Math.max(0, audio.currentTime - 15); };
  $('pl-fwd').onclick = function () { audio.currentTime = Math.min(audio.duration || 0, audio.currentTime + 15); };
  $('pl-speed').onclick = function () { sp = (sp + 1) % speeds.length; audio.playbackRate = speeds[sp]; ui(); save(); };
  $('pl-close').onclick = function () { audio.pause(); setMark(-1); player.hidden = true; document.body.classList.remove('listening'); save(); ui(); };
  $('pl-track').onclick = function (e) {
    var r = this.getBoundingClientRect(); if (audio.duration) audio.currentTime = (e.clientX - r.left) / r.width * audio.duration;
  };
  // Pressing a line while listening reads from there.
  document.getElementById('book').addEventListener('click', function (e) {
    if (player.hidden || e.target.closest('a, button')) return;
    var el = e.target.closest('h1, h2, h3, p, li, tr'); if (!el) return;
    for (var i = 0; i < lines.length; i++) if (lines[i].el === el) { audio.currentTime = lines[i].t; if (audio.paused) audio.play(); return; }
  });
  // Another chapter opened while listening: its reading is ready to play from its start.
  document.addEventListener('book:chapter', function (e) {
    if (player.hidden || e.detail === ch || !data[e.detail]) return;
    var was = !audio.paused; load(e.detail, 0, was); save();
  });
  addEventListener('pagehide', save);

  // A picture said aloud on a press: the chapter's reading waits while it is described, then carries on.
  var pics = JSON.parse(($('pic-data') || {}).textContent || '{}'), pa = $('pic-audio'), saying = null, resumeAfter = false;
  function stopPic() { if (saying) { saying.classList.remove('saying'); saying = null; } }
  function sayPic(el) {
    var p = pics[el.dataset.pic]; if (!p || !pa) return;
    if (saying === el && !pa.paused) { pa.pause(); stopPic(); if (resumeAfter) audio.play(); resumeAfter = false; return; }
    stopPic();
    resumeAfter = resumeAfter || !audio.paused; audio.pause();
    saying = el; el.classList.add('saying');
    pa.src = p.src; pa.playbackRate = speeds[sp]; pa.play().catch(stopPic);
  }
  if (pa) pa.addEventListener('ended', function () { stopPic(); if (resumeAfter) audio.play(); resumeAfter = false; });
  document.getElementById('book').addEventListener('click', function (e) {
    var el = e.target.closest('pre.pic'); if (!el) return;
    e.stopPropagation(); sayPic(el);
  }, true);
  document.getElementById('book').addEventListener('keydown', function (e) {
    var el = e.target.closest && e.target.closest('pre.pic');
    if (el && (e.key === 'Enter' || e.key === ' ')) { e.preventDefault(); sayPic(el); }
  });

  // Back after a reload: the player where it was, paused (a browser won't play without a press), the line marked.
  if (st.on && st.ch && data[st.ch]) {
    player.hidden = false; document.body.classList.add('listening');
    // The chapter listened to, at its second; a link opened to another chapter is read from its start instead.
    var cur = R.current();
    if (cur === 'cover' || !data[cur]) { R.show(st.ch); cur = st.ch; }
    if (cur !== st.ch) st.t = 0;
    load(cur, st.t, false); setTimeout(function () { var i = -1; for (var n = 0; n < lines.length && lines[n].t <= st.t; n++) i = n; if (st.t) { setMark(i); if (lines[i]) lines[i].el.scrollIntoView({ block: 'center' }); } }, 60);
  }
  ui();
})();
