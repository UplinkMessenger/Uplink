// Read-only post-release checks. Run from the same revision as the deployed site.
import assert from 'node:assert/strict';
import { fileURLToPath } from 'node:url';
import { readWidget, scriptTag } from './lib/widget_script.mjs';
import { ORIGIN } from './lib/site_facts.mjs';

const widget = readWidget(fileURLToPath(new URL('../apps/website/public/sdk/', import.meta.url)));
const sdk = 'https://satellite.im/sdk/';
async function get(url, type) {
  const response = await fetch(url, { redirect: 'error', signal: AbortSignal.timeout(15000) });
  assert.equal(response.status, 200, url);
  assert.match(response.headers.get('content-type') ?? '', type, url);
  return response;
}

const script = await get(sdk + widget.file, /javascript/);
assert.equal(script.headers.get('access-control-allow-origin'), '*');
assert.ok(widget.bytes.equals(Buffer.from(await script.arrayBuffer())), 'Deployed widget and local pin differ');
console.log('Verified published script, CORS and integrity');

const text = async (path, type = /text\/plain/) => (await get(ORIGIN + path, type)).text();
const sitemap = await text('/sitemap.xml', /xml/);
for (const path of ['/', '/about/', '/download/', '/docs/sdk/', '/docs/sdk/install/', '/docs/sdk/web/']) {
  const page = await text(path, /text\/html/);
  assert.ok(page.includes('rel="canonical" href="' + ORIGIN + path + '"'), 'Wrong canonical on ' + path);
  assert.ok(sitemap.includes('<loc>' + ORIGIN + path + '</loc>'), 'Missing sitemap entry for ' + path);
  assert.ok(!/<meta [^>]*noindex/i.test(page), 'Blocked page ' + path);
  if (path === '/docs/sdk/web/') {
    assert.ok(page.includes('id="widget-builder"') && page.includes(widget.integrity), 'Outdated web guide');
  }
  console.log('Verified ' + path);
}
const index = await text('/llms.txt');
assert.ok(index.slice(0, 1500).includes('/docs/sdk/web.md'), 'Missing website chat quickstart');
for (const path of ['/docs/sdk/web.md', '/llms-full.txt']) {
  const md = await text(path, path.endsWith('.md') ? /text\/markdown/ : /text\/plain/);
  assert.ok(md.includes(scriptTag(widget)), 'Outdated widget embed on ' + path);
}
console.log('Verified agent index and Markdown embeds');
