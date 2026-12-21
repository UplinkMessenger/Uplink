/* A deal room's link, opened in the browser (apps/website/public/d/index.html; relay/lib/shares.dart; lib/files/deal_link.dart).

   The link is satellite.im/d/#<id>.<key>, or #<id>.<key>@<host> for a link made on another relay. <key> is 32 bytes in
   base64url: the description of the link (its files' names, sizes and keys) and every view's record are sealed with
   it (AES-256-GCM, a fresh 12-byte nonce before each, bound to words of their own). Each file is sealed in chunks as a
   Files space seals it (lib/net/file_seal.dart): nonce = the file's 8 bytes then the chunk's number, bound to
   "ghost-file v1", the blob's id, the chunk's number and whether it is the last. */
(() => {
  'use strict';
  const $ = (id) => document.getElementById(id);
  const enc = new TextEncoder(), dec = new TextDecoder();
  const MANIFEST_AAD = enc.encode('uplink-share v1'), VIEW_AAD = enc.encode('uplink-share view v1'), FILE_LABEL = enc.encode('ghost-file v1');

  const b64 = (s) => Uint8Array.from(atob(s.replace(/-/g, '+').replace(/_/g, '/') + '==='.slice((s.length + 3) % 4)), (c) => c.charCodeAt(0));
  const tob64 = (u) => btoa(String.fromCharCode(...u));
  const unhex = (h) => Uint8Array.from(h.match(/../g) || [], (x) => parseInt(x, 16));
  const be32 = (n) => [(n >>> 24) & 255, (n >>> 16) & 255, (n >>> 8) & 255, n & 255];
  const cat = (...parts) => { const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0)); let at = 0; for (const p of parts) { out.set(p, at); at += p.length; } return out; };
  // In words, as the app says it (lib/files/file_kinds.dart fileSize).
  const size = (n) => n < 1e3 ? `${n} B` : n < 1e6 ? `${Math.round(n / 1e3)} KB` : n < 1e9 ? `${n < 1e7 ? (n / 1e6).toFixed(1) : Math.round(n / 1e6)} MB` : `${(n / 1e9).toFixed(1)} GB`;

  // What a file is, by its name's ending and else its type, and each kind's icon: the app's own (lib/files/
  // file_kinds.dart, lib/ui/files_space/file_badge.dart; Phosphor's duotone icons, MIT). Its colour is in the page's
  // styles, by data-kind. test/deal_link_test.dart holds the endings to the app's.
  const ENDINGS = {
    image: 'jpg jpeg png apng gif webp heic heif bmp svg tif tiff avif ico',
    video: 'mp4 mov m4v mkv webm avi 3gp wmv',
    audio: 'mp3 m4a aac wav flac ogg oga opus aiff aif amr mid midi',
    pdf: 'pdf',
    doc: 'doc docx odt rtf pages epub',
    sheet: 'xls xlsx ods csv tsv numbers',
    slides: 'ppt pptx odp key',
    archive: 'zip rar 7z tar gz tgz bz2 xz dmg iso apk pkg',
    code: 'dart js mjs ts tsx jsx py rb go rs java kt kts swift c h cc cpp hpp cs php sh zsh bash ps1 sql html htm css scss json yaml yml toml xml gradle lua r scala vue svelte',
    text: 'txt md markdown log ini cfg conf srt vtt',
  };
  const ICONS = {
    image: '<path d="M224,56V178.06l-39.72-39.72a8,8,0,0,0-11.31,0L147.31,164,97.66,114.34a8,8,0,0,0-11.32,0L32,168.69V56a8,8,0,0,1,8-8H216A8,8,0,0,1,224,56Z" opacity="0.2"/><path d="M216,40H40A16,16,0,0,0,24,56V200a16,16,0,0,0,16,16H216a16,16,0,0,0,16-16V56A16,16,0,0,0,216,40Zm0,16V158.75l-26.07-26.06a16,16,0,0,0-22.63,0l-20,20-44-44a16,16,0,0,0-22.62,0L40,149.37V56ZM40,172l52-52,80,80H40Zm176,28H194.63l-36-36,20-20L216,181.38V200ZM144,100a12,12,0,1,1,12,12A12,12,0,0,1,144,100Z"/>',
    video: '<path d="M32,176H224v24a8,8,0,0,1-8,8H40a8,8,0,0,1-8-8ZM216,48H40a8,8,0,0,0-8,8V80H224V56A8,8,0,0,0,216,48Z" opacity="0.2"/><path d="M216,40H40A16,16,0,0,0,24,56V200a16,16,0,0,0,16,16H216a16,16,0,0,0,16-16V56A16,16,0,0,0,216,40ZM40,88h80v80H40Zm96-16V56h32V72Zm-16,0H88V56h32Zm0,112v16H88V184Zm16,0h32v16H136Zm0-16V88h80v80Zm80-96H184V56h32ZM72,56V72H40V56ZM40,184H72v16H40Zm176,16H184V184h32v16Z"/>',
    audio: '<path d="M208,164a28,28,0,1,1-28-28A28,28,0,0,1,208,164ZM52,168a28,28,0,1,0,28,28A28,28,0,0,0,52,168Z" opacity="0.2"/><path d="M212.92,17.69a8,8,0,0,0-6.86-1.45l-128,32A8,8,0,0,0,72,56V166.08A36,36,0,1,0,88,196V110.25l112-28v51.83A36,36,0,1,0,216,164V24A8,8,0,0,0,212.92,17.69ZM52,216a20,20,0,1,1,20-20A20,20,0,0,1,52,216ZM88,93.75V62.25l112-28v31.5ZM180,184a20,20,0,1,1,20-20A20,20,0,0,1,180,184Z"/>',
    pdf: '<path d="M200,176H104s8,6,8,16a24,24,0,0,1-48,0V64A24,24,0,0,0,40,40H176a24,24,0,0,1,24,24Z" opacity="0.2"/><path d="M96,104a8,8,0,0,1,8-8h64a8,8,0,0,1,0,16H104A8,8,0,0,1,96,104Zm8,40h64a8,8,0,0,0,0-16H104a8,8,0,0,0,0,16Zm128,48a32,32,0,0,1-32,32H88a32,32,0,0,1-32-32V64a16,16,0,0,0-32,0c0,5.74,4.83,9.62,4.88,9.66h0A8,8,0,0,1,24,88a7.89,7.89,0,0,1-4.79-1.61h0C18.05,85.54,8,77.61,8,64A32,32,0,0,1,40,32H176a32,32,0,0,1,32,32V168h8a8,8,0,0,1,4.8,1.6C222,170.46,232,178.39,232,192ZM96.26,173.48A8.07,8.07,0,0,1,104,168h88V64a16,16,0,0,0-16-16H67.69A31.71,31.71,0,0,1,72,64V192a16,16,0,0,0,32,0c0-5.74-4.83-9.62-4.88-9.66A7.82,7.82,0,0,1,96.26,173.48ZM216,192a12.58,12.58,0,0,0-3.23-8h-94a26.92,26.92,0,0,1,1.21,8,31.82,31.82,0,0,1-4.29,16H200A16,16,0,0,0,216,192Z"/>',
    doc: '<path d="M208,88H152V32Z" opacity="0.2"/><path d="M213.66,82.34l-56-56A8,8,0,0,0,152,24H56A16,16,0,0,0,40,40V216a16,16,0,0,0,16,16H200a16,16,0,0,0,16-16V88A8,8,0,0,0,213.66,82.34ZM160,51.31,188.69,80H160ZM200,216H56V40h88V88a8,8,0,0,0,8,8h48V216Zm-32-80a8,8,0,0,1-8,8H96a8,8,0,0,1,0-16h64A8,8,0,0,1,168,136Zm0,32a8,8,0,0,1-8,8H96a8,8,0,0,1,0-16h64A8,8,0,0,1,168,168Z"/>',
    sheet: '<path d="M88,104v96H32V104Z" opacity="0.2"/><path d="M224,48H32a8,8,0,0,0-8,8V192a16,16,0,0,0,16,16H216a16,16,0,0,0,16-16V56A8,8,0,0,0,224,48ZM40,112H80v32H40Zm56,0H216v32H96ZM216,64V96H40V64ZM40,160H80v32H40Zm176,32H96V160H216v32Z"/>',
    slides: '<path d="M208,40V208H152V40Z" opacity="0.2"/><path d="M224,200h-8V40a8,8,0,0,0-8-8H152a8,8,0,0,0-8,8V80H96a8,8,0,0,0-8,8v40H48a8,8,0,0,0-8,8v64H32a8,8,0,0,0,0,16H224a8,8,0,0,0,0-16ZM160,48h40V200H160ZM104,96h40V200H104ZM56,144H88v56H56Z"/>',
    archive: '<path d="M216,96v96a8,8,0,0,1-8,8H48a8,8,0,0,1-8-8V96Z" opacity="0.2"/><path d="M224,48H32A16,16,0,0,0,16,64V88a16,16,0,0,0,16,16v88a16,16,0,0,0,16,16H208a16,16,0,0,0,16-16V104a16,16,0,0,0,16-16V64A16,16,0,0,0,224,48ZM208,192H48V104H208ZM224,88H32V64H224V88ZM96,136a8,8,0,0,1,8-8h48a8,8,0,0,1,0,16H104A8,8,0,0,1,96,136Z"/>',
    code: '<path d="M208,88H152V32Z" opacity="0.2"/><path d="M181.66,146.34a8,8,0,0,1,0,11.32l-24,24a8,8,0,0,1-11.32-11.32L164.69,152l-18.35-18.34a8,8,0,0,1,11.32-11.32Zm-72-24a8,8,0,0,0-11.32,0l-24,24a8,8,0,0,0,0,11.32l24,24a8,8,0,0,0,11.32-11.32L91.31,152l18.35-18.34A8,8,0,0,0,109.66,122.34ZM216,88V216a16,16,0,0,1-16,16H56a16,16,0,0,1-16-16V40A16,16,0,0,1,56,24h96a8,8,0,0,1,5.66,2.34l56,56A8,8,0,0,1,216,88Zm-56-8h28.69L160,51.31Zm40,136V96H152a8,8,0,0,1-8-8V40H56V216H200Z"/>',
    text: '<path d="M216,64V168a16,16,0,0,1-16,16H40V64Z" opacity="0.2"/><path d="M32,64a8,8,0,0,1,8-8H216a8,8,0,0,1,0,16H40A8,8,0,0,1,32,64Zm8,48H168a8,8,0,0,0,0-16H40a8,8,0,0,0,0,16Zm176,24H40a8,8,0,0,0,0,16H216a8,8,0,0,0,0-16Zm-48,40H40a8,8,0,0,0,0,16H168a8,8,0,0,0,0-16Z"/>',
    other: '<path d="M208,88H152V32Z" opacity="0.2"/><path d="M213.66,82.34l-56-56A8,8,0,0,0,152,24H56A16,16,0,0,0,40,40V216a16,16,0,0,0,16,16H200a16,16,0,0,0,16-16V88A8,8,0,0,0,213.66,82.34ZM160,51.31,188.69,80H160ZM200,216H56V40h88V88a8,8,0,0,0,8,8h48V216Z"/>',
    play: '<path d="M228.23,134.69,84.15,222.81A8,8,0,0,1,72,216.12V39.88a8,8,0,0,1,12.15-6.69l144.08,88.12A7.82,7.82,0,0,1,228.23,134.69Z" opacity="0.2"/><path d="M232.4,114.49,88.32,26.35a16,16,0,0,0-16.2-.3A15.86,15.86,0,0,0,64,39.87V216.13A15.94,15.94,0,0,0,80,232a16.07,16.07,0,0,0,8.36-2.35L232.4,141.51a15.81,15.81,0,0,0,0-27ZM80,215.94V40l143.83,88Z"/>',
  };
  const LABELS = { image: 'Picture', video: 'Video', audio: 'Audio', pdf: 'PDF', doc: 'Document', sheet: 'Spreadsheet', slides: 'Slides', archive: 'Archive', code: 'Code', text: 'Text', other: 'File' };
  const byEnding = new Map(Object.entries(ENDINGS).flatMap(([k, all]) => all.split(' ').map((e) => [e, k])));
  const endingOf = (name) => { const dot = name.lastIndexOf('.'); return dot <= 0 || dot === name.length - 1 ? '' : name.slice(dot + 1).toLowerCase(); };
  const kindOf = (f) => {
    const known = byEnding.get(endingOf(f.n));
    if (known) return known;
    const t = (f.m || '').toLowerCase(), has = (...words) => words.some((w) => t.includes(w));
    return t.startsWith('image/') ? 'image' : t.startsWith('video/') ? 'video' : t.startsWith('audio/') ? 'audio' : t === 'application/pdf' ? 'pdf'
      : has('zip', 'compressed', 'tar') ? 'archive' : has('spreadsheet', 'excel') ? 'sheet' : has('presentation', 'powerpoint') ? 'slides'
      : has('word', 'opendocument.text') ? 'doc' : t.startsWith('text/') ? 'text' : 'other';
  };
  // The type a file's bytes are given here: its own only where this page draws it. Anything else is plain words or
  // bytes, so a page someone shared is never opened as a page of this site.
  const typeOf = (f) => {
    const kind = kindOf(f), t = (f.m || '').toLowerCase(), end = endingOf(f.n);
    if (kind === 'image') return t.startsWith('image/') ? t : end === 'svg' ? 'image/svg+xml' : `image/${end === 'jpg' ? 'jpeg' : end}`;
    if (kind === 'video') return t.startsWith('video/') ? t : end === 'webm' ? 'video/webm' : 'video/mp4';
    if (kind === 'audio') return t.startsWith('audio/') ? t : 'audio/mpeg';
    if (kind === 'pdf') return 'application/pdf';
    return kind === 'text' || kind === 'code' || end === 'csv' || end === 'tsv' ? 'text/plain;charset=utf-8' : 'application/octet-stream';
  };
  const icon = (name) => {
    const el = document.createElement('span');
    el.className = 'icon';
    el.innerHTML = `<svg viewBox="0 0 256 256" fill="currentColor" aria-hidden="true">${ICONS[name]}</svg>`;
    return el;
  };

  const say = (title, sub, err) => { $('title').textContent = title; $('sub').textContent = sub; $('sub').classList.toggle('err', !!err); };
  // How the link opened, and what was looked at, by kind alone: never the link's id, key, title, sender or files'
  // names, nor the viewer's name or email (apps/website/public/stats.js, which may not have loaded yet: it is deferred too).
  const stat = (event, props) => { const go = () => { try { window.uplinkStats && window.uplinkStats(event, props); } catch (_) {} }; if (window.uplinkStats) go(); else addEventListener('DOMContentLoaded', go, { once: true }); };

  const m = /^#([0-9a-f]{32})\.([A-Za-z0-9_-]{43})(?:@([a-z0-9.-]+(?::\d{1,5})?))?$/.exec(location.hash);
  if (!m) { stat('site_deal_open', { result: 'incomplete' }); return say('This link is incomplete', 'Ask whoever shared it to send it again, all of it.', true); }
  const [, id, keyText, host] = m;
  // A relay on this computer (a try of a relay of one's own) is plain http; any other, https.
  const base = `${host ? `${/^(127\.0\.0\.1|localhost)(:|$)/.test(host) ? 'http' : 'https'}://${host}` : location.origin}/share/${id}`;
  // Not kept in the address bar's history beyond this page.
  let key, manifest, viewer = null;

  const open = async (sealed, aad) => {
    const all = b64(sealed);
    return new Uint8Array(await crypto.subtle.decrypt({ name: 'AES-GCM', iv: all.slice(0, 12), additionalData: aad }, key, all.slice(12)));
  };
  const seal = async (plain, aad) => {
    const iv = crypto.getRandomValues(new Uint8Array(12));
    return tob64(cat(iv, new Uint8Array(await crypto.subtle.encrypt({ name: 'AES-GCM', iv, additionalData: aad }, key, plain))));
  };

  const view = async (f) => {
    try {
      const v = await seal(enc.encode(JSON.stringify({ n: viewer?.n || '', e: viewer?.e || '', f, ua: navigator.userAgent.slice(0, 160) })), VIEW_AAD);
      await fetch(`${base}/view`, { method: 'POST', body: JSON.stringify({ v }), headers: { 'content-type': 'application/json' }, keepalive: true });
    } catch (_) {}
  };

  // One file, fetched and opened a chunk at a time: whole, or only its chunks from [from] up to [to].
  const fetchFile = async (f, onProgress, from = 0, to = Infinity) => {
    const chunk = f.c || 262144, total = f.z, all = Math.max(1, Math.ceil(total / chunk));
    const n = Math.min(to, all), part = from > 0 || n < all;
    const res = await fetch(`${base}/blob/${f.b}`, part ? { headers: { range: `bytes=${from * (chunk + 16)}-${Math.min(n * (chunk + 16), total + all * 16) - 1}` } } : {});
    if (res.status === 410) throw new Error('This link is no longer open.');
    if (!res.ok || (part && res.status !== 206)) throw new Error('The file couldn\'t be fetched.');
    const reader = res.body.getReader();
    const fileKey = await crypto.subtle.importKey('raw', b64(f.k), 'AES-GCM', false, ['decrypt']);
    const prefix = b64(f.p), blobId = unhex(f.b);
    const parts = [];
    let buf = new Uint8Array(0), index = from, done = 0;
    const openOne = async (sealed) => {
      const last = index === all - 1;
      const plain = await crypto.subtle.decrypt({ name: 'AES-GCM', iv: cat(prefix, be32(index)), additionalData: cat(FILE_LABEL, blobId, be32(index), [last ? 1 : 0]) }, fileKey, sealed);
      parts.push(new Uint8Array(plain));
      done += plain.byteLength;
      index++;
      onProgress(done / Math.max(1, total));
    };
    for (;;) {
      const { value, done: end } = await reader.read();
      if (value) buf = cat(buf, value);
      while (index < n) {
        const want = (index < all - 1 ? chunk : total - (all - 1) * chunk) + 16;
        if (buf.length < want) break;
        await openOne(buf.slice(0, want));
        buf = buf.slice(want);
      }
      if (end || index >= n) break;
    }
    reader.cancel().catch(() => {});
    if (index !== n) throw new Error('The file came back cut short.');
    return new Blob(parts, { type: typeOf(f) });
  };

  // A watermark of the viewer's name, email and the day, tiled across the file.
  const markUrl = () => {
    const words = [viewer?.n, viewer?.e, new Date().toISOString().slice(0, 10)].filter(Boolean).join(' · ');
    const esc = words.replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
    const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="420" height="220"><text x="20" y="130" transform="rotate(-24 210 110)" font-family="Inter,system-ui,sans-serif" font-size="17" font-weight="600" fill="white">${esc}</text></svg>`;
    return `url("data:image/svg+xml;charset=utf-8,${encodeURIComponent(svg)}")`;
  };

  // --- the tiles' pictures ---------------------------------------------------------------------------------------
  // A picture's or a video's small copy, made here from the file itself as its tile comes into view (the link's
  // description has no room for one). Looking at the grid is not looking at a file: only opening one is written as a view.
  const THUMB = 400, MOST_PICTURE = 20 << 20, VIDEO_START = 6 << 20, VIDEO_INDEX = 12 << 20, MOST_KEPT = 64 << 20;
  const kept = new Map();   // pictures already fetched whole for their tiles, so opening one is at once
  let keptBytes = 0;

  const small = (source, w, h, video = false) => {
    if (!w || !h) throw new Error('nothing to draw');
    // The middle of it, square, as the app's tiles crop.
    const side = Math.min(w, h), px = Math.min(THUMB, side), c = document.createElement('canvas');
    c.width = c.height = Math.max(1, Math.round(px));
    const g = c.getContext('2d');
    g.imageSmoothingQuality = 'high';
    g.drawImage(source, (w - side) / 2, (h - side) / 2, side, side, 0, 0, c.width, c.height);
    if (!g.getImageData(c.width >> 1, c.height >> 1, 1, 1).data[3] && video) throw new Error('no frame yet');
    c.setAttribute('aria-hidden', 'true');
    return c;
  };
  const within = (ms, work) => Promise.race([work, new Promise((_, no) => setTimeout(() => no(new Error('too slow')), ms))]);

  const pictureThumb = async (f) => {
    const blob = await fetchFile(f, () => {});
    if (keptBytes + blob.size <= MOST_KEPT) { kept.set(f.b, blob); keptBytes += blob.size; }
    const url = URL.createObjectURL(blob), img = new Image();
    try {
      img.src = url;
      await within(15000, img.decode());
      // A drawing with no size of its own is drawn as a square.
      return small(img, img.naturalWidth || THUMB, img.naturalHeight || THUMB);
    } finally { URL.revokeObjectURL(url); }
  };

  // A long video's first seconds, with the index of it all, which a site writes first and a phone last: a few
  // megabytes however long it is, and enough for a browser to draw a frame from the start. The index says where each
  // frame is from the file's beginning, so it holds where the rest of the pictures between the two is left out.
  const videoStart = async (f) => {
    const chunk = f.c || 262144, quiet = () => {}, some = Math.ceil(VIDEO_START / chunk);
    if (f.z <= some * chunk) return fetchFile(f, quiet);
    const head = new Uint8Array(await (await fetchFile(f, quiet, 0, some)).arrayBuffer()), look = new DataView(head.buffer);
    // The file's own boxes (MP4, MOV), one after another: each its size, then its name.
    const boxes = (d, p) => { const z = d.getUint32(p); return { name: String.fromCharCode(d.getUint8(p + 4), d.getUint8(p + 5), d.getUint8(p + 6), d.getUint8(p + 7)), size: z === 1 ? Number(d.getBigUint64(p + 8)) : z, long: z === 1 }; };
    let p = 0, pictures = -1;
    while (p + 16 <= head.length) {
      const b = boxes(look, p);
      if (p === 0 && !/^(ftyp|wide|mdat|moov|free|skip)$/.test(b.name)) return new Blob([head], { type: typeOf(f) });   // a WebM, say
      if (b.name === 'moov' || b.size < 8) return new Blob([head], { type: typeOf(f) });
      if (b.name === 'mdat') pictures = p;
      p += b.size;
    }
    if (pictures < 0 || p >= f.z || f.z - p > VIDEO_INDEX) throw new Error('no index near');
    const from = Math.floor(p / chunk), end = new Uint8Array(await (await fetchFile(f, quiet, from)).arrayBuffer()).slice(p - from * chunk);
    // The pictures' box, made to end where its start does.
    if (boxes(look, pictures).long) look.setBigUint64(pictures + 8, BigInt(head.length - pictures));
    else look.setUint32(pictures, head.length - pictures);
    return new Blob([head, end], { type: typeOf(f) });
  };
  const videoThumb = async (f) => {
    const url = URL.createObjectURL(await videoStart(f)), v = document.createElement('video');
    try {
      // No more than it needs: buffering on into the part left out is an error, and no frame.
      v.muted = true; v.playsInline = true; v.preload = 'metadata';
      const on = (event) => new Promise((yes, no) => { v.addEventListener(event, () => yes(true), { once: true }); v.addEventListener('error', () => no(new Error('not shown')), { once: true }); });
      const known = on('loadedmetadata'), first = on('loadeddata');
      first.catch(() => {});
      v.src = url;
      await within(15000, known);
      // The first frame, where the browser gives one without being asked (an iPhone's doesn't); then a later one, past a
      // black start. A video whose middle isn't here may not get that far, and keeps its first.
      let made = null;
      if (await within(2500, first).catch(() => false)) { try { made = small(v, v.videoWidth, v.videoHeight, true); } catch (_) {} }
      try {
        const there = on('seeked'), long = Number.isFinite(v.duration) ? v.duration : 0;
        v.currentTime = Math.min(1, long / 10) || 0.01;
        await within(made ? 4000 : 10000, there);
        made = small(v, v.videoWidth, v.videoHeight, true);
      } catch (e) { if (!made) throw e; }
      return made;
    } finally { v.removeAttribute('src'); v.load(); URL.revokeObjectURL(url); }
  };

  const waiting = [];
  let running = 0;
  const next = () => {
    while (running < 3 && waiting.length) {
      const { f, face } = waiting.shift();
      running++;
      face.classList.add('coming');
      (kindOf(f) === 'video' ? videoThumb(f) : pictureThumb(f)).then((c) => {
        c.className = 'thumb';
        face.prepend(c);
        face.classList.add('pictured');
        if (kindOf(f) === 'video') { const p = icon('play'); p.className = 'play'; face.append(p); }
        if (manifest.wm) face.append(marked());
      }).catch(() => {}).finally(() => { face.classList.remove('coming'); running--; next(); });
    }
  };
  const wantsThumb = (f) => {
    if (navigator.connection?.saveData) return false;
    const kind = kindOf(f);
    return f.z > 0 && (kind === 'video' || (kind === 'image' && f.z <= MOST_PICTURE));
  };

  const marked = () => {
    const mark = document.createElement('div');
    mark.className = 'mark';
    mark.style.backgroundImage = markUrl();
    return mark;
  };

  // --- one file, opened ------------------------------------------------------------------------------------------
  let shown = null, at = -1, turn = 0;
  const drop = () => { if (shown) URL.revokeObjectURL(shown); shown = null; };
  const show = async (i) => {
    const f = manifest.f[i], mine = ++turn, kind = kindOf(f), box = $('view'), many = manifest.f.length > 1;
    at = i;
    if (many && !box.open) box.showModal();
    $('v-name').textContent = f.n;
    $('v-size').textContent = many ? `${size(f.z)} · ${i + 1} of ${manifest.f.length}` : size(f.z);
    $('v-save').hidden = true;
    $('v-note').textContent = manifest.dl ? '' : 'Whoever shared this turned downloads off.';
    const stage = $('stage');
    const words = Object.assign(document.createElement('p'), { textContent: 'Unsealing… 0%' });
    stage.replaceChildren(words);
    drop();
    try {
      const blob = kept.get(f.b) || await fetchFile(f, (p) => { words.textContent = `Unsealing… ${Math.round(p * 100)}%`; });
      const text = /^text\//.test(blob.type) ? await blob.text() : null;
      // Another file was asked for, or the viewer closed, while this one came.
      if (mine !== turn) return;
      const url = shown = URL.createObjectURL(blob);
      const cannot = () => {
        const p = document.createElement('div');
        p.className = 'cannot';
        p.dataset.kind = kind;
        p.append(icon(kind), Object.assign(document.createElement('p'), { textContent: manifest.dl ? 'This kind of file can\'t be shown here. Download it to open it.' : 'This kind of file can\'t be shown here.' }));
        return p;
      };
      let el;
      if (kind === 'image') {
        el = Object.assign(document.createElement('img'), { src: url, alt: f.n });
        el.addEventListener('error', () => el.replaceWith(cannot()));   // a HEIC in a browser that reads none
      } else if (kind === 'video' || kind === 'audio') el = Object.assign(document.createElement(kind), { src: url, controls: true });
      else if (kind === 'pdf') el = Object.assign(document.createElement('iframe'), { src: url, title: f.n });
      else if (text !== null) el = Object.assign(document.createElement('pre'), { textContent: text });
      else el = cannot();
      stage.replaceChildren(el);
      if (manifest.wm) stage.appendChild(marked());
      const sort = (f.m || '').split('/')[0] || 'other';
      stat('site_deal_file_view', { kind: sort, downloads: !!manifest.dl, watermark: !!manifest.wm });
      if (manifest.dl) Object.assign($('v-save'), { href: url, download: f.n, hidden: false, onclick: () => stat('site_deal_file_save', { kind: sort }) });
      view(i);
    } catch (e) {
      if (mine === turn) stage.replaceChildren(Object.assign(document.createElement('p'), { className: 'err', textContent: e.message || 'The file couldn\'t be opened.' }));
    }
  };
  const step = (by) => show((at + by + manifest.f.length) % manifest.f.length);
  $('v-prev').addEventListener('click', () => step(-1));
  $('v-next').addEventListener('click', () => step(1));
  $('v-close').addEventListener('click', () => $('view').close());
  $('view').addEventListener('click', (e) => { if (e.target === $('view') && manifest.f.length > 1) $('view').close(); });
  $('view').addEventListener('close', () => { if ($('view').open) return; turn++; $('stage').replaceChildren(); drop(); document.querySelectorAll('ul.files button')[at]?.focus(); });
  $('view').addEventListener('keydown', (e) => {
    if (manifest.f.length < 2 || /^(VIDEO|AUDIO|PRE)$/.test(e.target.tagName)) return;
    if (e.key === 'ArrowLeft') step(-1);
    else if (e.key === 'ArrowRight') step(1);
  });

  const room = () => {
    $('gate').hidden = true;
    $('room').hidden = false;
    view(-1);
    // One file is simply shown, in the page.
    if (manifest.f.length === 1) {
      $('view').classList.add('alone');
      $('view').setAttribute('open', '');
      return show(0);
    }
    const list = $('files');
    const seen = new IntersectionObserver((all) => {
      for (const e of all) {
        if (!e.isIntersecting) continue;
        seen.unobserve(e.target);
        waiting.push({ f: manifest.f[+e.target.dataset.i], face: e.target });
      }
      next();
    }, { rootMargin: '200px' });
    manifest.f.forEach((f, i) => {
      const li = document.createElement('li'), b = document.createElement('button'), face = document.createElement('span'), kind = kindOf(f), ending = endingOf(f.n);
      b.type = 'button';
      b.title = f.n;
      b.setAttribute('aria-label', `${f.n}, ${LABELS[kind]}, ${size(f.z)}`);
      face.className = 'face';
      face.dataset.kind = kind;
      face.dataset.i = i;
      face.append(icon(kind));
      if (ending && ending.length <= 5) face.append(Object.assign(document.createElement('span'), { className: 'ending', textContent: ending.toUpperCase() }));
      b.append(face, Object.assign(document.createElement('span'), { className: 'name', textContent: f.n }), Object.assign(document.createElement('span'), { className: 'size', textContent: size(f.z) }));
      b.addEventListener('click', () => show(i));
      li.appendChild(b);
      list.appendChild(li);
      if (wantsThumb(f)) seen.observe(face);
    });
  };

  (async () => {
    try {
      key = await crypto.subtle.importKey('raw', b64(keyText), 'AES-GCM', false, ['encrypt', 'decrypt']);
    } catch (_) {
      stat('site_deal_open', { result: 'incomplete' });
      return say('This link is incomplete', 'Ask whoever shared it to send it again, all of it.', true);
    }
    let res;
    try {
      res = await fetch(base, { cache: 'no-store' });
    } catch (_) {
      stat('site_deal_open', { result: 'unreachable' });
      return say('Can\'t reach the files', 'Check your connection and reload the page.', true);
    }
    const j = await res.json().catch(() => ({}));
    if (res.status === 410) stat('site_deal_open', { result: j.gone === 'revoked' ? 'revoked' : 'expired' });
    else if (!res.ok) stat('site_deal_open', { result: 'missing' });
    if (res.status === 410) return say(j.gone === 'revoked' ? 'This link was turned off' : 'This link has run out', 'Ask whoever shared it for a new one.', true);
    if (!res.ok) return say('No such link', 'It may have been removed. Ask whoever shared it for a new one.', true);
    try {
      manifest = JSON.parse(dec.decode(await open(j.manifest, MANIFEST_AAD)));
    } catch (_) {
      stat('site_deal_open', { result: 'unsealable' });
      return say('This link doesn\'t open', 'Part of it may be missing. Ask whoever shared it to send it again.', true);
    }
    document.title = `${manifest.t || 'Shared files'} · Uplink`;
    stat('site_deal_open', { result: 'ok', files: manifest.f.length, watermark: !!manifest.wm, downloads: !!manifest.dl, other_relay: !!host });
    const count = `${manifest.f.length} file${manifest.f.length === 1 ? '' : 's'}`;
    const until = j.expires ? `, open until ${new Date(j.expires).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' })}` : '';
    say(manifest.t || 'Shared files', `${manifest.from ? `From ${manifest.from} · ` : ''}${count}${until}`);
    if (!manifest.wm) return room();
    const kept = `deal:${id}`;
    try { viewer = JSON.parse(localStorage.getItem(kept) || 'null'); } catch (_) {}
    if (viewer?.n && viewer?.e) return room();
    $('gate').hidden = false;
    $('gate').addEventListener('submit', (e) => {
      e.preventDefault();
      viewer = { n: $('g-name').value.trim(), e: $('g-email').value.trim() };
      if (!viewer.n || !/\S+@\S+\.\S+/.test(viewer.e)) return;
      try { localStorage.setItem(kept, JSON.stringify(viewer)); } catch (_) {}
      room();
    });
  })();
})();
