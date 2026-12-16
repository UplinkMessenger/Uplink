// The reader: one chapter at a time, and your place kept in this browser (localStorage) so you pick up where you were.
(function () {
  var KEY = 'uplink-book-progress';
  var store = { get: function (k) { try { return localStorage.getItem(k); } catch (e) { return null; } },
                set: function (k, v) { try { localStorage.setItem(k, v); } catch (e) {} } };
  var state; try { state = JSON.parse(store.get(KEY)) || {}; } catch (e) { state = {}; }
  state.read = state.read || {};
  var $ = function (id) { return document.getElementById(id); };
  var chapters = Array.prototype.slice.call(document.querySelectorAll('.chapter'));
  var ids = chapters.map(function (c) { return c.id; });
  var words = {}; var total = 0;
  chapters.forEach(function (c) { var w = +(c.dataset.words || 0); words[c.id] = w; total += w; });
  var current = null;

  function save() { store.set(KEY, JSON.stringify(state)); }
  function frac() {
    var max = document.documentElement.scrollHeight - innerHeight;
    return max <= 0 ? 1 : Math.min(1, Math.max(0, scrollY / max));
  }
  function bookRead() {
    var done = 0;
    for (var id in words) done += words[id] * Math.min(1, state.read[id] || 0);
    return total ? done / total : 0;
  }
  function paint() {
    var p = bookRead();
    $('progress').style.width = (p * 100).toFixed(1) + '%';
    $('book-read').textContent = Math.round(p * 100) + '% read';
    document.querySelectorAll('.contents a[data-ch]').forEach(function (a) {
      var id = a.dataset.ch; var r = state.read[id] || 0;
      var bar = a.querySelector('.toc-bar i'); if (bar) bar.style.width = (Math.min(1, r) * 100) + '%';
      a.parentNode.classList.toggle('done', r >= 0.97);
      a.setAttribute('aria-current', id === current ? 'true' : 'false');
    });
  }
  function label(el, id) {
    var c = $(id);
    el.classList.toggle('off', !c);
    if (c) { el.href = '#' + id; el.querySelector('span').textContent = c.dataset.title; }
  }
  function show(id, opts) {
    opts = opts || {};
    if (ids.indexOf(id) < 0) id = 'cover';
    chapters.forEach(function (c) { c.hidden = c.id !== id; });
    current = id;
    var i = ids.indexOf(id);
    label($('prev'), ids[i - 1]); label($('next'), ids[i + 1]);
    $('prevnext').hidden = id === 'cover';
    $('bar-title').textContent = id === 'cover' ? document.title : $(id).dataset.title;
    if (opts.anchor && $(opts.anchor)) { $(opts.anchor).scrollIntoView(); }
    else {
      var go = function () { scrollTo(0, (opts.frac || 0) * (document.documentElement.scrollHeight - innerHeight)); };
      go(); requestAnimationFrame(go);
    }
    if (!opts.keepHash) history.replaceState(null, '', '#' + (opts.anchor || id));
    if ($(id).classList.contains('part')) { state.read[id] = 1; }
    if (id !== 'cover') { state.pos = { ch: id, frac: opts.frac || 0, at: Date.now() }; save(); }
    paint();
    document.dispatchEvent(new CustomEvent('book:chapter', { detail: id }));
  }
  function chapterOf(el) { while (el && !(el.classList && el.classList.contains('chapter'))) el = el.parentNode; return el; }
  function route(hash, opts) {
    var h = decodeURIComponent((hash || '').replace(/^#/, ''));
    if (!h) return false;
    if (ids.indexOf(h) >= 0) { show(h, opts); return true; }
    var el = $(h); var ch = el && chapterOf(el);
    if (ch) { show(ch.id, Object.assign({}, opts, { anchor: h })); return true; }
    return false;
  }

  var tick = null;
  addEventListener('scroll', function () {
    if (tick || !current || current === 'cover') return;
    tick = setTimeout(function () {
      tick = null;
      var f = frac();
      state.pos = { ch: current, frac: f, at: Date.now() };
      state.read[current] = Math.max(state.read[current] || 0, f > 0.97 ? 1 : f);
      save(); paint();
    }, 300);
  }, { passive: true });

  document.addEventListener('click', function (e) {
    var a = e.target.closest && e.target.closest('a[href^="#"]');
    if (!a) return;
    var h = a.getAttribute('href');
    if (h === '#' ) { e.preventDefault(); return; }
    e.preventDefault();
    closeToc();
    route(h);
  });

  // Contents.
  function openToc() { $('toc').hidden = false; $('scrim').hidden = false; $('open-toc').setAttribute('aria-expanded', 'true');
    var on = $('toc').querySelector('[aria-current="true"]'); if (on) on.scrollIntoView({ block: 'center' }); }
  function closeToc() { $('toc').hidden = true; $('scrim').hidden = true; $('open-toc').setAttribute('aria-expanded', 'false'); }
  // On a wide screen the contents button folds the sidebar away and back, remembered across reloads; Full screen folds
  // it too and hides the browser's own frame (Matt, 2026-12-15: "collapse the sidebar and have a full screen reading
  // experience").
  var wide = matchMedia('(min-width: 840px)'), SIDE = 'uplink-book-side-off';
  function sideOff(on, keep) { document.body.classList.toggle('side-off', on); $('open-toc').setAttribute('aria-expanded', String(!on));
    if (!keep) try { localStorage.setItem(SIDE, on ? '1' : ''); } catch (e) {} }
  try { if (localStorage.getItem(SIDE)) sideOff(true, true); } catch (e) {}
  $('open-toc').onclick = function () {
    if (wide.matches) return sideOff(!document.body.classList.contains('side-off'));
    $('toc').hidden ? openToc() : closeToc(); };
  var sideBefore = false;
  function setFull(on) {
    if (on) { sideBefore = document.body.classList.contains('side-off'); document.body.classList.add('full', 'side-off');
      if (window.UplinkBook) window.UplinkBook.full(true);
      else if (document.documentElement.requestFullscreen && !document.fullscreenElement) document.documentElement.requestFullscreen().catch(function () {}); }
    else { document.body.classList.remove('full'); sideOff(sideBefore, true); if (window.UplinkBook) window.UplinkBook.full(false);
      if (document.fullscreenElement && document.exitFullscreen) document.exitFullscreen().catch(function () {}); }
    $('full').setAttribute('aria-pressed', String(on)); $('full').setAttribute('aria-label', on ? 'Leave full screen' : 'Full screen');
  }
  document.addEventListener('mousemove', function (e) { if (document.body.classList.contains('full')) document.body.classList.toggle('bar-peek', e.clientY < 60); });
  if ('serviceWorker' in navigator && location.protocol === 'https:') navigator.serviceWorker.register('sw.js').catch(function () {});
  $('full').onclick = function () { setFull(!document.body.classList.contains('full')); };
  document.addEventListener('fullscreenchange', function () { if (!document.fullscreenElement && document.body.classList.contains('full')) setFull(false); });
  $('close-toc').onclick = closeToc; $('scrim').onclick = closeToc;

  // Light or dark, as the docs do, and the text's size.
  // The installed app's title bar (and a phone's browser bar) in the page's own ground, black or white with the theme,
  // never the browser's grey (Matt, 2026-12-15).
  function barColour() { var m = $('theme-color'); if (m) m.content = getComputedStyle(document.body).getPropertyValue('--bg').trim() || '#040406';
    if (window.UplinkBook && m) window.UplinkBook.bar(m.content); } // the Android app's bars (tool/book-apk)
  barColour();
  // The reading themes, as an e-reader's (Matt, 2026-12-15: "appear more like an ebook with color"): paper, white and
  // night, in turn. Paper and white are the docs' light look with warm grounds; night is the docs' dark.
  var THEMES = ['paper', 'white', 'dark'], NAMES = { paper: 'Paper', white: 'White', dark: 'Night' }; // white, not sepia (Matt)
  function themeNow() { var r = document.documentElement; return r.dataset.theme === 'dark' ? 'dark' : (THEMES.indexOf(r.dataset.paper) >= 0 ? r.dataset.paper : 'paper'); }
  function themeLabel() { var n = THEMES[(THEMES.indexOf(themeNow()) + 1) % 3]; $('theme').setAttribute('aria-label', 'Theme: ' + NAMES[themeNow()] + '. Switch to ' + NAMES[n]); $('theme').title = NAMES[themeNow()] + ' (switch to ' + NAMES[n] + ')'; }
  $('theme').onclick = function () {
    var r = document.documentElement, next = THEMES[(THEMES.indexOf(themeNow()) + 1) % 3];
    r.dataset.theme = next === 'dark' ? 'dark' : 'light';
    if (next === 'dark') delete r.dataset.paper; else r.dataset.paper = next;
    store.set('uplink-book-theme', next); barColour(); themeLabel(); toast(NAMES[next]);
  };
  themeLabel();
  var size = parseInt(store.get('uplink-book-size') || '17', 10);
  $('size-now').textContent = size;
  $('size').onclick = function () { $('sizes').hidden = !$('sizes').hidden; $('size').setAttribute('aria-expanded', String(!$('sizes').hidden)); };
  $('sizes').addEventListener('click', function (e) {
    var b = e.target.closest('button'); if (!b) return;
    var f = frac();
    size = Math.min(26, Math.max(13, size + (+b.dataset.step)));
    document.documentElement.style.setProperty('--read-size', size + 'px');
    $('size-now').textContent = size; store.set('uplink-book-size', String(size));
    scrollTo(0, f * (document.documentElement.scrollHeight - innerHeight));
  });

  addEventListener('keydown', function (e) {
    if (e.target.closest && e.target.closest('input, textarea')) return;
    var i = ids.indexOf(current);
    if (e.key === 'ArrowRight' && ids[i + 1]) show(ids[i + 1]);
    if (e.key === 'ArrowLeft' && ids[i - 1]) show(ids[i - 1]);
    if ((e.key === 'f' || e.key === 'F') && !e.metaKey && !e.ctrlKey && !e.altKey) $('full').click();
    if (e.key === '\\' && wide.matches) $('open-toc').click();
    if (e.key === 'Escape') { closeToc(); $('sizes').hidden = true; }
  });
  addEventListener('hashchange', function () { route(location.hash); });

  // For Read along (listen.js): open a chapter, and which is open.
  window.bookReader = { show: show, current: function () { return current; } };

  $('start').onclick = function () { show(ids[1]); };
  $('resume-go').onclick = function () { if (state.pos) show(state.pos.ch, { frac: state.pos.frac }); };

  function toast(text, action, fn) {
    var t = $('toast'); t.innerHTML = ''; var s = document.createElement('span'); s.textContent = text; t.appendChild(s);
    if (action) { var b = document.createElement('button'); b.type = 'button'; b.textContent = action; b.onclick = function () { t.hidden = true; fn(); }; t.appendChild(b); }
    t.hidden = false; clearTimeout(toast.t); toast.t = setTimeout(function () { t.hidden = true; }, 6000);
  }

  // Opening: a link to a place goes there; otherwise back to where you were, or the cover.
  var opening = decodeURIComponent(location.hash.replace(/^#/, ''));
  var savedHere = state.pos && state.pos.ch === opening ? { frac: state.pos.frac } : {};
  if (!route(location.hash, savedHere)) {
    var pos = state.pos;
    if (pos && ids.indexOf(pos.ch) > 0) {
      show(pos.ch, { frac: pos.frac });
      toast('Picked up where you left off.', 'Cover', function () { show('cover'); });
    } else show('cover');
  }
  if (state.pos && ids.indexOf(state.pos.ch) > 0) { $('resume').hidden = false; $('resume-title').textContent = $(state.pos.ch).dataset.title; }
})();
