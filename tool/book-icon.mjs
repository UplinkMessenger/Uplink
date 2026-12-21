#!/usr/bin/env node
/**
 * The books' app icons (Matt, 2026-12-15: "change the PWA icon to be like a book icon with uplink on it"): an open book
 * in the site's black and white with Uplink's mark on its pages, drawn in a browser and saved as PNGs beside each book
 * (icon-512.png, icon-192.png, icon-180.png, and a maskable one with room round it).
 *   node tool/book-icon.mjs
 */
import { readFileSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const PW = process.env.PLAYWRIGHT ?? `${process.env.HOME}/.npm/_npx/e41f203b7505f1fb/node_modules`;
const { chromium } = createRequire(join(PW, 'x.js'))('playwright');
const logo = `data:image/webp;base64,${readFileSync(join(ROOT, 'apps/website/public/art/uplink-logo.webp')).toString('base64')}`;
const BOOKS = { the_book: 'GUIDE', under_the_hood: 'UNDER THE HOOD' };
const html = (label, pad) => `<!doctype html><html><head><style>
html,body{margin:0;width:512px;height:512px;background:#000;overflow:hidden}
.w{position:absolute;inset:${pad}px;display:flex;flex-direction:column;align-items:center;justify-content:center}
svg{width:100%;height:auto;display:block}
.l{font:italic 900 ${label.length > 6 ? 30 : 40}px/1 Saira, 'Helvetica Neue', Arial, sans-serif;letter-spacing:.06em;color:#fff;margin-top:6%}
</style><link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Saira:ital,wght@1,900&display=swap"></head><body><div class="w">
<svg viewBox="0 0 400 260">
 <path d="M200 46 C150 20 70 18 22 34 V236 C70 220 150 222 200 248 Z" fill="#fff"/>
 <path d="M200 46 C250 20 330 18 378 34 V236 C330 220 250 222 200 248 Z" fill="#e6e6e6"/>
 <path d="M200 46 V248" stroke="#000" stroke-width="5"/>
 <path d="M8 50 V252 C70 236 150 238 200 262 C250 238 330 236 392 252 V50" fill="none" stroke="#fff" stroke-width="9" stroke-linejoin="round"/>
 <image href="${logo}" x="44" y="84" width="128" height="99" style="filter:invert(1)"/>
 <g stroke="#000" stroke-width="9" stroke-linecap="round" opacity=".85"><path d="M236 92 H344"/><path d="M236 126 H344"/><path d="M236 160 H320"/><path d="M236 194 H336"/></g>
</svg><div class="l">${label}</div></div></body></html>`;
const browser = await chromium.launch();
const page = await browser.newPage({ viewport: { width: 512, height: 512 } });
for (const [dir, label] of Object.entries(BOOKS)) {
  for (const [name, pad] of [['icon', 52], ['icon-maskable', 104]]) {
    await page.setContent(html(label, pad), { waitUntil: 'networkidle' });
    writeFileSync(join(ROOT, 'apps/website/public/docs', dir, `${name}-512.png`), await page.screenshot());
  }
}
await browser.close();
console.log('book icons drawn');
