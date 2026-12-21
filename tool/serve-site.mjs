#!/usr/bin/env node
/**
 * Serves apps/website/public/ on this computer, for looking at it in a browser before it ships.
 *
 *   node tool/serve-site.mjs [folder] [port]      apps/website/public/ and 8792 unless said
 *
 * Byte ranges are answered, which a film needs before Safari will play it (python3 -m http.server does not answer
 * them). Files are served uncached on 127.0.0.1. Only the public newsletter
 * count is kept in memory for five minutes when no local copy exists.
 */
import { createServer } from 'node:http';
import { createReadStream, existsSync, statSync } from 'node:fs';
import { dirname, extname, join, normalize, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
const root = resolve(process.argv[2] || join(dirname(fileURLToPath(import.meta.url)), '..', 'apps/website/public')), port = +process.argv[3] || 8792;
const types = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript', '.mjs': 'text/javascript', '.wasm': 'application/wasm', '.css': 'text/css', '.webp': 'image/webp', '.png': 'image/png', '.jpg': 'image/jpeg', '.json': 'application/json', '.svg': 'image/svg+xml', '.ttf': 'font/ttf', '.woff2': 'font/woff2', '.bin': 'application/octet-stream', '.txt': 'text/plain', '.mp4': 'video/mp4', '.webm': 'video/webm' };
// Deployment links newsletter.json into the site. A local build lacks that
// link, so read only the public total, without forwarding any request data.
let latestCount, nextCheck = 0, checking;
async function newsletterCount(res) {
  if (Date.now() >= nextCheck) {
    checking ??= (async () => {
      try {
        const response = await fetch('https://uplinkmessenger.com/newsletter.json', {
          signal: AbortSignal.timeout(5000),
        });
        if (!response.ok) return;
        const {subscribed, at} = await response.json();
        if (Number.isSafeInteger(subscribed) && subscribed >= 0) {
          latestCount = JSON.stringify({subscribed, at});
        }
      } catch {
        // Retain the last successful count when offline.
      } finally {
        nextCheck = Date.now() + (latestCount ? 300000 : 30000);
        checking = undefined;
      }
    })();
    await checking;
  }
  res.writeHead(latestCount ? 200 : 503, {'Content-Type': 'application/json', 'Cache-Control': 'no-store'});
  res.end(latestCount ?? '{}');
}

createServer((req, res) => {
  let p = decodeURIComponent(new URL(req.url, 'http://x').pathname);
  if (p.endsWith('/')) p += 'index.html';
  const file = join(root, normalize(p));
  if (p === '/newsletter.json' && req.method === 'GET' && !existsSync(file) && existsSync(join(root, 'news.js'))) {
    return newsletterCount(res);
  }
  if (!file.startsWith(root) || !existsSync(file) || !statSync(file).isFile()) { res.writeHead(404); return res.end('not found'); }
  const size = statSync(file).size, type = types[extname(file)] || 'application/octet-stream';
  const m = /^bytes=(\d*)-(\d*)$/.exec(req.headers.range || '');
  if (m) {
    const start = m[1] ? +m[1] : size - +m[2], end = m[1] && m[2] ? Math.min(+m[2], size - 1) : size - 1;
    res.writeHead(206, { 'Content-Type': type, 'Content-Range': `bytes ${start}-${end}/${size}`, 'Content-Length': end - start + 1, 'Accept-Ranges': 'bytes' });
    return createReadStream(file, { start, end }).pipe(res);
  }
  res.writeHead(200, { 'Content-Type': type, 'Content-Length': size, 'Accept-Ranges': 'bytes', 'Cache-Control': 'no-store' });
  createReadStream(file).pipe(res);
}).listen(port, '127.0.0.1', () => console.log('serving', root, 'on', port));
