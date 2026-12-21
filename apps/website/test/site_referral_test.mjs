import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {test} from 'node:test';
import {runInNewContext} from 'node:vm';

const html = readFileSync(new URL('../public/add/index.html', import.meta.url), 'utf8');
const script = html.match(/<script>([\s\S]+?)<\/script>/)[1];
const key = 'abcdef0123456789abcdef0123456789';
const pass = '/add/maya?ref=K7PQ2MXR#' + key;
const domain = 'https://uplinkmessenger.com';

async function load({url=pass, userAgent='Android', maxTouchPoints=0, blocked=false, feed=null}={}) {
  const copied = [], fetched = [];
  const elements = {};
  const document = {
    getElementById(id) {
      return elements[id] ??= {
        setAttribute(k, v) { this[k] = v; },
        prepend(a) { this.primary = a; },
        addEventListener(name, callback) { this['on' + name] = callback; },
        remove() { this.removed = true; },
      };
    },
  };
  const navigator = {userAgent, maxTouchPoints, clipboard: {async writeText(text) {
    if (blocked) throw Error('denied');
    copied.push(text);
  }}};
  const fetch = async path => {
    fetched.push(path);
    return {ok: !!feed, json: async () => feed};
  };
  runInNewContext(script, {document, navigator, URLSearchParams, location: new URL(domain + url), fetch});
  await new Promise(resolve => setImmediate(resolve));
  return {...elements, copied, fetched};
}

test('download and open preserve the referral, key and relay without passing them to release feeds', async () => {
  const url = pass + '@friends.example:8443';
  const p = await load({url});
  assert.equal(p.kind.textContent, 'Stardust for Two');
  assert.equal(p.open.href, 'ghostmsg:/' + url);
  assert.equal(p.actions.primary, p.get);
  assert.deepEqual(p.fetched, ['/apk.json']);
  assert.equal(p.get.href, '/uplink.apk');
  assert.deepEqual(p.copied, []);
  await p.get.onclick();
  assert.deepEqual(p.copied, [domain + url]);
  assert.match(p.terms.textContent, /friends.example:8443/);
  assert.equal(decodeURIComponent(p.browser.href.split('#invite=')[1]), domain + url);
  await p.copy.onclick();
  assert.equal(p.copied[1], 'K7PQ2MXR');
});

test('native downloads prefer the platform release and give a usable fallback when pasting is blocked', async () => {
  const mac = await load({userAgent:'Macintosh', blocked:true, feed:{url:'mac.zip', dmg:{url:'mac.dmg'}}});
  assert.equal(mac.get.href, '/mac.dmg');
  await mac.get.onclick();
  assert.match(mac.note.textContent, /K7PQ2MXR/);
  assert.match(mac.note.textContent, /Open in Uplink/);
  const windows = await load({userAgent:'Windows', feed:{url:'https://other.example/setup.exe'}});
  assert.equal(windows.get.href, '/uplink-setup.exe');
  const linux = await load({userAgent:'Linux', feed:{url:'uplink-latest.deb'}});
  assert.equal(linux.get.href, '/uplink-latest.deb');
});

test('iPhone, iPad and browser-only devices have a direct web signup and native open, without copying', async () => {
  for (const userAgent of ['iPhone','Macintosh','CrOS']) {
    const p = await load({userAgent, maxTouchPoints:5});
    assert.equal(p.get.href, '/app/#invite=' + encodeURIComponent(domain + pass));
    assert.equal(p.open.href, 'ghostmsg:/' + pass);
    assert.deepEqual(p.copied, []);
    assert.deepEqual(p.fetched, []);
  }
});

test('invalid invites cannot inject links, and a plain add-me link stays a friend request', async () => {
  for (const suffix of ['', '?ref=bad', '?ref=K7PQ2MXR&ref=ABCDEF23', '?ref=ABCDEF23%23bad']) {
    const p = await load({url:'/add/maya' + suffix + '#' + key});
    assert.equal(p.open.href, 'ghostmsg://add/maya#' + key);
    assert.deepEqual(p.fetched, []);
    assert.equal(p.code, undefined);
  }
  for (const url of ['/add/j..o', '/add/maya?ref=K7PQ2MXR#broken',pass+'@localhost',pass+'@x.example@other.example']) {
    assert.equal((await load({url})).open.removed, true);
  }
});

test('the current host routes /add/ on both mobile platforms', () => {
  const read = file => readFileSync(new URL('../../../'+file, import.meta.url), 'utf8');
  const apple = JSON.parse(read('apps/website/public/.well-known/apple-app-site-association'));
  assert.ok(apple.applinks.details.some(d => d.paths.includes('/add/*') && d.appID === 'F6ZAL7ANAD.com.infamousvague.ghostmessaging'));
  for (const flavor of ['', '+Vpn']) assert.match(read('apps/uplink/ios/Runner/Runner'+flavor+'.entitlements'), /applinks:uplinkmessenger\.com/);
  assert.match(read('apps/uplink/android/app/src/main/AndroidManifest.xml'), /host="uplinkmessenger\.com" android:pathPrefix="\/add\/"/);
  assert.match(read('apps/uplink/android/app/src/main/kotlin/com/infamousvague/ghostmessaging/MainActivity.kt'), /ownHost.*host == "uplinkmessenger\.com"/);
});
