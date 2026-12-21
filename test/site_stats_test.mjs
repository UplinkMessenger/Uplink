import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
import { webcrypto } from 'node:crypto';

const tracker = readFileSync(new URL('../apps/website/public/stats.js', import.meta.url), 'utf8');
function page({ referrer = '', href = 'https://satellite.im/add/private?utm_source=launch&utm_term=abc%40example.com#secret',
  blocked = false, privacy = {}, PerformanceObserver, store = new Map(), status = 200 } = {}) {
  const sent = [], listeners = {};
  let time = 1800000000000;
  class Clock extends Date { static now() { return time; } }
  class Anchor {
    constructor(url) { this.href = url; this.classList = { contains: () => false }; }
    closest(selector) { return selector === 'a[href]' ? this : null; }
  }
  const listen = (name, fn) => { listeners[name] = fn; };
  const document = { referrer, hidden: false, addEventListener: listen };
  const browser = {
    navigator: { userAgent: 'desktop', ...privacy }, screen: {}, innerWidth: 1000, innerHeight: 600,
    document, PerformanceObserver, Date: Clock, URL, URLSearchParams, location: new URL(href), crypto: webcrypto, Element: Anchor,
    addEventListener: listen, setTimeout: fn => fn(),
    fetch: async (_, request) => {
      sent.push(JSON.parse(request.body).batch[0]);
      if (!status) throw Error('offline');
      return { status };
    },
  };
  browser.window = browser;
  for (const name of ['localStorage', 'sessionStorage']) {
    if (blocked) Object.defineProperty(browser, name, { get() { throw Error('storage denied'); } });
    else browser[name] = { getItem: k => store.get(k), setItem: (k, v) => store.set(k, v) };
  }
  runInNewContext(tracker, browser);
  return {
    sent, listeners, document, stat: browser.uplinkStats,
    click(url) { listeners.click?.({ target: new Anchor(url) }); return sent.at(-1)?.event; },
    advance(ms) { time += ms; },
  };
}

test('private paths, fragments, addresses and external referrer paths stay out of events', () => {
  const p = page({ referrer: 'https://uplinkmessenger.com/c/private?user=private#private', blocked: true });
  p.stat('site_invite_join', { result: 'joined', email: 'private', title: 'private', key: 'private', room_id: 'private' });
  assert.doesNotMatch(JSON.stringify(p.sent), /private|secret|example/);
  assert.equal(p.sent[0].properties.$referrer, 'https://uplinkmessenger.com/c/*');
  assert.equal(p.sent[1].properties.$process_person_profile, false);
  assert.equal(p.sent[1].properties.utm_source, 'launch');
  assert.equal(page({ referrer: 'https://external.test/path' }).sent[0].properties.$referrer, 'https://external.test');
  for (const privacy of [{ globalPrivacyControl: true }, { doNotTrack: '1' }]) {
    const off = page({ privacy });
    off.stat('site_call_started');
    off.click('/app/');
    assert.deepEqual(off.sent, []);
  }
  assert.equal(page({ href: 'http://localhost/', blocked: true }).sent.length, 0);
});

test('known assistant sources survive without exposing room links or arbitrary domains', () => {
  const guide = 'https://uplinkmessenger.com/docs/sdk/web/';
  const p = page({ href: guide + '?utm_source=chatgpt.com&utm_term=private.test#secret' });
  p.stat('site_embed_copy', { mode: 'live', template: false });
  p.stat('site_demo_ready', { where: 'widget', mode: 'live' });
  p.click('https://satellite.im/app/admin/');
  assert.equal(p.sent[0].properties.utm_source, 'chatgpt.com');
  assert.deepEqual(p.sent.slice(1).map(e => e.event), ['site_embed_copy', 'site_demo_ready', 'site_admin_open']);
  assert.doesNotMatch(JSON.stringify(p.sent), /private|secret/);
  assert.doesNotMatch(JSON.stringify(page({ href: guide + '?utm_source=private.test' }).sent), /private/);
});

test('visible time excludes hidden time, BFCache and pagehide do not double count', () => {
  const p = page();
  p.advance(1234);
  p.document.hidden = true;
  p.listeners.visibilitychange();
  p.listeners.pagehide();
  p.advance(50000);
  p.document.hidden = false;
  p.listeners.pageshow();
  p.listeners.visibilitychange();
  p.advance(200);
  p.listeners.pagehide();
  assert.deepEqual(p.sent.map(e => e.event), ['$pageview', '$pageleave', '$pageleave']);
  assert.deepEqual(p.sent.slice(1).map(e => e.properties.visible_ms), [1234, 200]);
});

test('entry campaign follows the visit, active clicks extend it and idle clicks rotate it', () => {
  const store = new Map();
  const entry = page({ store }).sent[0].properties;
  const p = page({ store, href: 'https://satellite.im/download/' });
  for (let i = 0; i < 2; i++) {
    p.advance(25 * 60000);
    p.click('/uplink.apk');
    assert.equal(p.sent.at(-1).properties.$session_id, entry.$session_id);
    assert.equal(p.sent.at(-1).properties.utm_source, 'launch');
  }
  p.advance(31 * 60000);
  p.click('/uplink.apk');
  assert.equal(p.sent.at(-2).event, '$pageview');
  assert.notEqual(p.sent.at(-1).properties.$session_id, entry.$session_id);
  assert.equal(p.sent.at(-1).properties.utm_source, undefined);
});

test('conversion categories and owned domains stay separate', () => {
  const p = page();
  for (const [url, event] of Object.entries({
    '/uplink.apk': 'download', '/uplink-keys.zip': 'extension_download', '/app/': 'web_app_open',
    '/app/admin/': 'admin_open', '/uplink-admin-mac.dmg': 'admin_download', '/uplink-admin-setup.exe': 'admin_download',
    '/downloads/uplink-under-the-hood.apk': 'demo_download', '/uplink-relay-mac.dmg': 'relay_download',
    'https://uplinkmessenger.com/download/': 'download_page', 'ghostmsg://join/private': 'deep_link',
    'https://satellite.im.external.test/': 'outbound', '/docs/': 'docs_click',
  })) assert.equal(p.click(url), 'site_' + event, url);
  assert.doesNotMatch(JSON.stringify(p.sent), /private/);
});

test('bounded retry uses one UUID and skips permanent failures', async () => {
  for (const status of [0, 429, 503, 400]) {
    const p = page({ status });
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(p.sent.length, status === 400 ? 1 : 2);
    assert.equal(p.sent[0].uuid, p.sent.at(-1).uuid);
  }
});

test('vitals contain only numeric measurements and are emitted once even when restored', () => {
  const entries = {
    'paint': [{ name: 'first-contentful-paint', startTime: 120 }],
    'largest-contentful-paint': [{ startTime: 340, url: 'private' }, { startTime: 450, element: 'private' }],
    'layout-shift': [{ startTime: 100, value: .1 }, { startTime: 250, value: .4 },
      { startTime: 350, value: .9, hadRecentInput: true }, { startTime: 2100, value: .15 }],
  };
  class Observer {
    static supportedEntryTypes = Object.keys(entries);
    observe({ type }) { this.type = type; }
    takeRecords() { return entries[this.type]; }
    disconnect() {}
  }
  const p = page({ PerformanceObserver: Observer });
  p.listeners.pagehide();
  p.listeners.pageshow();
  p.listeners.pagehide();
  const samples = p.sent.filter(e => e.event === '$web_vitals');
  assert.equal(samples.length, 1);
  const metrics = samples[0].properties;
  assert.equal(metrics.$web_vitals_FCP_value, 120);
  assert.equal(metrics.$web_vitals_LCP_value, 450);
  assert.equal(metrics.$web_vitals_CLS_value, .5);
  assert.equal(metrics.$pageview_id, p.sent[0].properties.$pageview_id);
  assert.doesNotMatch(JSON.stringify(samples), /private/);
});

test('partner form reports validation, rate limiting, failure and completion without the fields', async () => {
  const listeners = {}, stats = [];
  const elements = Object.fromEntries(['name', 'org', 'email', 'kind', 'what', 'website'].map(k => [k, { value: 'private', focus() {} }]));
  const form = {
    elements, addEventListener(name, fn) { listeners[name] = fn; }, reset() {},
    querySelectorAll: () => [elements.name, elements.email], querySelector: () => ({}),
  };
  let status = 429;
  const site = {
    location: { hash: '', pathname: '/partners/' },
    document: { getElementById: () => null, querySelectorAll: () => [], querySelector: s => s === '.pv-form' ? form : null },
    window: { uplinkStats: (event, fields) => stats.push([event, fields.result]) },
    fetch: async () => ({ status, ok: status === 200 }),
  };
  runInNewContext(readFileSync(new URL('../apps/website/public/pages.js', import.meta.url), 'utf8'), site);
  const submit = () => listeners.submit({ preventDefault() {} });
  await submit();
  elements.email.value = 'private@example.com';
  await submit();
  status = 500;
  await submit();
  status = 200;
  await submit();
  assert.deepEqual(stats.map(([, result]) => result), ['submitted', 'invalid', 'submitted', 'rate_limited', 'submitted', 'failed', 'submitted', 'done']);
  assert.ok(stats.every(([event]) => event === 'site_partner_request'));
});

test('call attempts from each route record a denied microphone without a name, code or raw error', async () => {
  const events = [], elements = {};
  const getElementById = id => elements[id] ??= {
    value: 'private', dataset: {}, classList: { toggle() {} }, querySelectorAll: () => [],
    firstElementChild: { lastChild: {} }, addEventListener(event, fn) { this[event] = fn; },
  };
  const browser = {
    navigator: { mediaDevices: { getUserMedia() {} } },
    location: new URL('https://satellite.im/'), document: { getElementById },
    window: { uplinkStats: (event, props) => events.push([event, props]) },
    addEventListener() {}, setTimeout, clearTimeout,
    newCode: () => 'private', readCode: () => ({ code: 'private' }),
    openMic: async () => { throw Object.assign(Error('private'), { name: 'NotAllowedError' }); },
  };
  const source = readFileSync(new URL('../apps/website/public/call.js', import.meta.url), 'utf8');
  runInNewContext(source.replace(/^import .*$/gm, ''), browser);
  await elements['call-start'].click();
  elements['call-join'].submit({ preventDefault() {} });
  await new Promise(resolve => setImmediate(resolve));
  await elements['call-enter'].click();
  await elements['call-again'].click();
  assert.deepEqual(events.filter(([event]) => event === 'site_call_started').map(([, p]) => p.route), ['new', 'code', 'invite', 'retry']);
  assert.equal(events.filter(([event, p]) => event === 'site_call_failed' && p.reason === 'denied').length, 4);
  assert.equal(events.filter(([event]) => event === 'site_call_joined').length, 0);
  assert.doesNotMatch(JSON.stringify(events), /private/);
});

test('newsletter validation and captcha load failures are separate from completed signups', async () => {
  const stats = [], handlers = {};
  const email = { value: 'private', addEventListener() {}, focus() {} };
  const form = {
    elements: new Proxy({}, { get: () => ({ value: '' }) }),
    querySelector: s => s === 'button' ? {} : email, addEventListener: (name, fn) => { handlers[name] = fn; },
  };
  const classList = { add() {}, remove() {}, toggle() {} };
  const card = { classList, querySelector: s => s === 'form' ? form : s === '.news-said' ? { classList } : null };
  const browser = {
    window: { uplinkStats: (event, props) => stats.push([event, props]) },
    document: { getElementById: () => card, createElement: () => ({}), head: { appendChild: s => queueMicrotask(s.onerror) } },
  };
  runInNewContext(readFileSync(new URL('../apps/website/public/news.js', import.meta.url), 'utf8'), browser);
  await handlers.submit({ preventDefault() {} });
  email.value = 'private@example.com';
  await handlers.submit({ preventDefault() {} });
  assert.deepEqual(stats.map(([, props]) => props.result), ['submitted', 'invalid', 'submitted', 'load_failed']);
  assert.doesNotMatch(JSON.stringify(stats), /private/);
});
