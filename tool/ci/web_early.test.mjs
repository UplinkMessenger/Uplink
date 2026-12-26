// The files the web app's page asks for ahead of time (tool/lib/web_early.mjs), run through web/flutter_bootstrap.js:
// each is fetched once, and one that failed is asked for again. Run with node --test.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { runInNewContext } from 'node:vm';
import { earlyFiles, loaderAsking, pageAsking } from '../lib/web_early.mjs';

const web = new URL('../../web/', import.meta.url);
const loader = readFileSync(new URL('flutter_bootstrap.js', web), 'utf8');
const families = [
  { family: 'Inter', fonts: [{ asset: 'assets/fonts/Inter.ttf' }, { asset: 'assets/fonts/Inter-Bold.ttf', weight: 700 }] },
  { family: 'Roboto', fonts: [{ asset: 'assets/fonts/Inter.ttf' }] },
  { family: 'packages/glacier/Icons', fonts: [{ asset: 'packages/glacier/assets/fonts/an icon.ttf' }] },
];
const files = earlyFiles(families);

// The page's own script (web/flutter_bootstrap.js), as a build leaves it, with `network` for the browser's fetch. What
// Flutter fills in is left out: its loader, and what that asks for, is no part of this.
function open(script, network) {
  const window = { fetch(...request) { return network(...request); } };
  const real = window.fetch;
  const document = { baseURI: 'https://satellite.im/app/', addEventListener() {} };
  const _flutter = { loader: { load() {} } };
  runInNewContext(script.replaceAll(/\{\{\w+\}\}/g, ''), { window, document, _flutter, URL });
  return { window, real };
}
const answer = (words, ok = true) => ({ ok, words });

test('what the app starts from is asked for by the page: the core, the lists, every font on the list, the stylesheets', () => {
  assert.deepEqual(files, [
    'uplink_core.wasm',
    'assets/FontManifest.json',
    'assets/assets/fonts/Inter.ttf',
    'assets/assets/fonts/Inter-Bold.ttf',
    'assets/packages/glacier/assets/fonts/an icon.ttf',
    'assets/packages/glacier/assets/css/tokens.css',
    'assets/assets/css/ink.css',
    'assets/assets/css/app.css',
    'assets/AssetManifest.bin.json',
  ]);
  const asked = [];
  open(loaderAsking(loader, files), async (...request) => { asked.push(request); return answer('early'); });
  console.log('PERF|web2|files the app starts from that wait for its JavaScript to have run, of ' + files.length + '|' + (files.length - asked.length) + '|files');
  assert.deepEqual(asked, files.map(file => [file.replace(' ', '%20')]));
});

test('the page names the script and nothing else', () => {
  const page = readFileSync(new URL('index.html', web), 'utf8');
  const asking = pageAsking(page, 'main.dart.0123456789abcdef.js');
  const link = '<link rel="preload" as="script" href="main.dart.0123456789abcdef.js">';
  assert.equal(asking.split(link).length, 2);
  // After where the app is served from and what the page may do are said, and with every other word as it was.
  assert(asking.indexOf('<base ') < asking.indexOf(link) && asking.indexOf('http-equiv="Content-Security-Policy"') < asking.indexOf(link));
  assert(asking.indexOf(link) < asking.indexOf('</head>'));
  assert.equal(asking.replace('  ' + link + '\n', ''), page);
  assert.throws(() => pageAsking(page.replace('</head>', ''), 'main.dart.js'));
});

test('an answer asked for early is given once, to who asks for the file', async () => {
  const asked = [];
  const { window, real } = open(loaderAsking(loader, files), async (...request) => {
    asked.push(request);
    return answer(asked.length + ': ' + request[0]);
  });
  asked.length = 0;
  for (const [n, file] of files.slice(1).entries()) {
    // Flutter asks by the path; the whole address is the same file.
    const url = encodeURI(n % 2 ? 'https://satellite.im/app/' + file : file);
    assert.equal((await window.fetch(url)).words, n + 2 + ': ' + encodeURI(file));
  }
  assert.deepEqual(asked, []);
  // Asked for a second time, it is a request of its own, as it was.
  assert.equal((await window.fetch(encodeURI(files[1]))).words, '1: ' + files[1]);
  // The page's own fetch is back once nothing is left to give.
  assert.notEqual(window.fetch, real);
  assert.equal((await window.fetch(files[0])).words, '1: ' + files[0]);
  assert.equal(window.fetch, real);
  assert.equal(asked.length, 1);
});

test('everything else is asked for exactly as it is asked', async () => {
  const asked = [];
  const { window } = open(loaderAsking(loader, files), async (...request) => { asked.push(request); return answer('new'); });
  asked.length = 0;
  const request = { url: files[0] };
  const others = [[files[0], { method: 'HEAD' }], [files[0], undefined], [request], ['https://satellite.im/feedback', { method: 'POST' }], ['assets/assets/l10n/app_de.arb'], ['https://']];
  for (const other of others) assert.equal((await window.fetch(...other)).words, 'new');
  assert.deepEqual(asked, others);
  assert.equal(asked[2][0], request);
});

test('an answer that never came, or said no, is asked for again', async () => {
  let failing = true;
  const asked = [];
  const { window } = open(loaderAsking(loader, files), async (url) => {
    asked.push(url);
    if (failing && url === files[0]) throw new TypeError('Failed to fetch');
    return answer(url, !(failing && url === files[1]));
  });
  // Nobody has asked yet: a failure is nobody's to hear of.
  await new Promise(resolve => setImmediate(resolve));
  asked.length = 0;
  failing = false;
  assert.deepEqual([(await window.fetch(files[0])).ok, (await window.fetch(files[1])).ok], [true, true]);
  assert.deepEqual(asked, [files[0], files[1]]);
  // Still failing, it fails the app as it did.
  failing = true;
  const { window: offline } = open(loaderAsking(loader, files), async () => { throw new TypeError('Failed to fetch'); });
  await assert.rejects(offline.fetch(files[0]), /Failed to fetch/);
});

test('a build with no list changes nothing, and a list that has no one place stops the build', () => {
  const { window, real } = open(loader, () => assert.fail('asked for something'));
  assert.equal(window.fetch, real);
  assert.throws(() => loaderAsking(loaderAsking(loader, files), files), /once/);
});
