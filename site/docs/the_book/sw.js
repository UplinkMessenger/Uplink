// Uplink: The Complete Guide, offline (written by tool/build-book.mjs).
const PAGE = 'book-page-64dee861a4e8', MEDIA = 'book-media';
self.addEventListener('install', (e) => { self.skipWaiting(); e.waitUntil(caches.open(PAGE).then((c) => c.addAll(['./', 'cover.jpg', 'icon-192.png', 'icon-512.png']))); });
self.addEventListener('activate', (e) => e.waitUntil(caches.keys().then((ks) => Promise.all(ks.filter((k) => k.startsWith('book-page-') && k !== PAGE).map((k) => caches.delete(k)))).then(() => self.clients.claim())));
self.addEventListener('fetch', (e) => {
  const u = new URL(e.request.url);
  if (e.request.method !== 'GET' || u.origin !== location.origin) return;
  if (u.pathname.includes('/audio/')) {
    // Whole files are kept, and a ranged request (seeking) is answered from the kept file.
    e.respondWith(caches.open(MEDIA).then(async (c) => {
      let r = await c.match(u.pathname);
      if (!r) { try { const full = await fetch(u.pathname); if (full.ok) { await c.put(u.pathname, full.clone()); r = full; } } catch (_) {} }
      if (!r) return fetch(e.request);
      const range = e.request.headers.get('range');
      if (!range) return r;
      const buf = await r.arrayBuffer(), m = /bytes=(\d*)-(\d*)/.exec(range) || [], a = +m[1] || 0, b = m[2] ? +m[2] : buf.byteLength - 1;
      return new Response(buf.slice(a, b + 1), { status: 206, headers: { 'Content-Type': r.headers.get('Content-Type') || 'audio/mp4', 'Content-Range': 'bytes ' + a + '-' + b + '/' + buf.byteLength, 'Content-Length': String(b - a + 1), 'Accept-Ranges': 'bytes' } });
    }));
    return;
  }
  // The page: the network first, so an update shows, and the kept copy when offline.
  e.respondWith(fetch(e.request, u.pathname.endsWith('/') ? { cache: 'no-store' } : {}).then((r) => { if (r.ok && (u.pathname.endsWith('/') || u.pathname.endsWith('.jpg'))) { const k = r.clone(); caches.open(PAGE).then((c) => c.put(e.request, k)); } return r; })
    .catch(() => caches.match(e.request, { ignoreSearch: true }).then((r) => r || caches.match('./'))));
});
