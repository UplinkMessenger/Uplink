// Regenerate the static Orbit layers when the project list or art changes.
// Requires the same Playwright setup as build.mjs, plus cwebp.
import { createRequire } from 'node:module';
import { existsSync, mkdirSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { projects, projectAsset } from '../../public/tests/projects.mjs';

const { chromium } = createRequire(import.meta.url)('playwright');
const mac = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const executablePath = process.env.CHROME_PATH || (existsSync(mac) ? mac : undefined);
const out = fileURLToPath(new URL('../../public/tests/projects/', import.meta.url));
mkdirSync(out, { recursive: true });
const browser = await chromium.launch({ headless: true, executablePath });
try {
  const page = await browser.newPage({ viewport: { width: 1200, height: 480 }, deviceScaleFactor: 1.5 });
  await page.route(/^https?:/, req => req.abort());
  await page.goto(new URL('card.html', import.meta.url).href);
  await page.addStyleTag({ content: `
    main {height:480px; --cx:930px; --cy:194px}
    .type {left:60px; top:38%}
    h1 {margin-top:12px}
    .ring, .object {scale:.76; transform-origin:0 0}
    .byline {font-size:30px}
    .byline .logo {width:130px; height:auto}
  ` });
  for (const [path, card] of Object.entries(projects)) {
    if (process.argv.length > 2 && !process.argv.slice(2).includes(path)) continue;
    await page.evaluate(data => paint(data), { path, ...card });
    const input = await page.screenshot();
    execFileSync('cwebp', ['-quiet', '-q', '87', '-m', '6', '-o', out + projectAsset(path) + '.webp', '--', '-'], { input });
  }
} finally {
  await browser.close();
}
