import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

const read = path => readFileSync(new URL(path, import.meta.url), 'utf8');

test('widget examples separate site visitor identities from personal and privileged keys', () => {
  const keys = read('../pages/sdk/keys.html');
  const web = read('../pages/sdk/web.html');
  for (const page of [keys, web]) {
    assert.match(page, /device-only visitor/i);
    assert.match(page, /site-managed visitor/i);
    assert.match(page, /site can act as that visitor/i);
    assert.match(page, /never [^.]+personal Uplink account key/i);
  }
  assert.match(web, /owner key or administrator key/);
  assert.match(web, /chat\.keys = UplinkChat\.Keys\.fromHex\(siteVisitorKey\)/);
});

test('onboarding uses protected files and emits no private scalars', () => {
  for (const page of ['cli', 'global-chat']) {
    const html = read('../pages/sdk/' + page + '.html');
    assert.match(html, /uplink new "Acme Lobby" --key-file owner.key/);
    assert.doesNotMatch(html, /prints (?:the same two lines|both)|^UPLINK_KEY=/m);
  }
  for (const [lang, ext] of Object.entries({ go: 'go', rust: 'rs', dart: 'dart', ts: 'ts' })) {
    for (const file of ['keys', 'global-chat']) {
      const snippet = read(lang + '/' + file + '.' + ext);
      assert.doesNotMatch(snippet, /(?:log|print).*scalar_?hex/i);
      if (file === 'global-chat') assert.match(snippet, /UPLINK_OWNER_KEY/);
    }
  }
});
