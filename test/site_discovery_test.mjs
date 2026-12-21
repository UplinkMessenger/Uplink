// Check the same plain HTML and Markdown that search crawlers and coding tools receive.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createHash } from 'node:crypto';

const origin = 'https://uplinkmessenger.com';
const site = new URL('../apps/website/public/', import.meta.url);
const read = path => readFileSync(new URL('.' + path, site), 'utf8');
const urls = [...read('/sitemap.xml').matchAll(/<loc>([^<]+)<\/loc>/g)].map(m => m[1]);
const pages = new Map(urls.map(url => {
  assert.equal(new URL(url).origin, origin);
  return [url, read(new URL(url).pathname + 'index.html')];
}));

test('every sitemap page has a unique title and description, a heading and a matching canonical', t => {
  assert.equal(pages.size, urls.length);
  const titles = new Set(), descriptions = new Set();
  let alternates = 0, structured = 0;
  for (const [url, html] of pages) {
    const title = html.match(/<title>([^<]+)<\/title>/)?.[1];
    const description = html.match(/<meta name="description" content="([^"]+)"/)?.[1];
    assert.ok(title && !titles.has(title), 'Missing or duplicate title on ' + url);
    assert.ok(description && !descriptions.has(description), 'Missing or duplicate description on ' + url);
    titles.add(title);
    descriptions.add(description);
    assert.ok(/<h1[\s>]/.test(html), 'Missing H1 on ' + url);
    assert.ok(!/<meta [^>]*noindex/i.test(html), 'Blocked page ' + url);
    assert.equal(html.match(/<link rel="canonical" href="([^"]+)"/)?.[1], url);
    assert.equal(html.match(/<meta property="og:url" content="([^"]+)"/)?.[1], url);
    assert.ok(!html.includes('href="/#get"'), 'JS-only download link on ' + url);
    for (const [, block] of html.matchAll(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/g)) {
      assert.doesNotThrow(() => JSON.parse(block), 'JSON-LD on ' + url);
      structured++;
    }
    const md = html.match(/<link rel="alternate" type="text\/markdown" href="([^"]+)"/)?.[1];
    if (md) {
      const target = new URL(md, url);
      assert.equal(target.origin, origin);
      assert.ok(read(target.pathname).trim(), 'Missing Markdown for ' + url);
      alternates++;
    } else {
      for (const link of ['/docs/sdk/web/', '/docs/sdk/dashboard/', 'https://satellite.im/app/admin/', '/about/']) {
        assert.ok(html.includes('href="' + link + '"'), 'Missing ' + link + ' on ' + url);
      }
    }
  }
  t.diagnostic(pages.size + ' pages, ' + alternates + ' Markdown alternates, ' + structured + ' JSON-LD blocks');
});

test('all sitemap pages are reachable from home and links to sections have a target', () => {
  const visited = new Set([origin + '/']);
  for (const url of visited) {
    const html = pages.get(url);
    for (const [, href] of html.matchAll(/<a\b[^>]*?\shref="([^"]+)"/gi)) {
      const target = new URL(href, url);
      const key = target.origin + target.pathname;
      if (!pages.has(key)) continue;
      if (target.hash) {
        const id = decodeURIComponent(target.hash.slice(1));
        assert.ok(pages.get(key).includes('id="' + id + '"'), 'Unknown section ' + href + ' from ' + url);
      }
      visited.add(key);
    }
  }
  assert.deepEqual(urls.filter(url => !visited.has(url)), []);
});

test('developer entry points, installation instructions and Markdown use the same published widget', () => {
  const guide = read('/docs/sdk/web.md');
  const page = read('/docs/sdk/web/index.html');
  const complete = read('/llms-full.txt');
  const index = read('/llms.txt').slice(0, 1500);
  for (const slug of ['web','install','dashboard','global-chat']) assert.ok(index.includes('/docs/sdk/' + slug + '.md'));
  assert.ok(pages.has(origin + '/docs/sdk/web/'));
  assert.match(page.match(/<title>.*?<\/title>/)[0], /live chat widget/i);
  assert.match(guide, /Anyone with the link can read the room/);
  // The combined document adds a Source line just after each page heading.
  const withSource = guide.split('\n\n---\n\nThis page on the web:')[0].replace('\n\n', '\n\nSource: ' + origin + '/docs/sdk/web/\n\n');
  assert.ok(complete.includes(withSource));
  const install = read('/docs/sdk/install.md');
  assert.ok(install.includes('\x60\x60\x60sh\nnpm install @uplinkmessenger/uplink-sdk@0.1.0\n'));
  assert.ok(install.includes('GHOST_HUB_NAMES=127.0.0.1:8787'));
  const { version, file, integrity } = JSON.parse(read('/sdk/integrity.json'));
  const bytes = readFileSync(new URL('sdk/' + file, site));
  assert.equal(file, 'uplink-chat-' + version + '-' + createHash('sha256').update(bytes).digest('hex').slice(0, 12) + '.js');
  assert.equal(integrity, 'sha384-' + createHash('sha384').update(bytes).digest('base64'));
  assert.ok(bytes.equals(readFileSync(new URL('sdk/uplink-chat.js', site))));
  const pin = 'src="https://satellite.im/sdk/' + file + '" integrity="' + integrity + '"';
  const admin = readFileSync(new URL('../apps/admin/lib/ui/widget_script.g.dart', import.meta.url), 'utf8');
  assert.ok(admin.includes('<script ' + pin + ' crossorigin="anonymous" defer></script>'));
  for (const text of [guide, page]) {
    assert.ok(text.includes(pin + ' crossorigin="anonymous" defer'));
    assert.ok(text.includes(pin + ' crossOrigin="anonymous"'));
    for (const mode of ['live','chat','feed']) assert.ok(text.includes('mode="' + mode + '"'));
    assert.ok(!text.includes('<widget-script'));
  }
  assert.ok(read('/index.html').includes('class="embed-link" href="/docs/sdk/web/"'));
  assert.ok(read('/robots.txt').includes('Disallow: /app/'));
});
