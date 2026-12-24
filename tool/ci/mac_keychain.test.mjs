import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, before, test } from 'node:test';
import { fileURLToPath } from 'node:url';

// A key kept by the app under its old name ("Ghost Messaging.app") could not be deleted once the app was renamed and
// updated, so a phone paired then could not be unpaired (2026-12-24). The app's own KeychainItems.swift is compiled as
// it is and run by mac_keychain/items.swift on a keychain made here: the person's own is never opened.
const root = fileURLToPath(new URL('../../', import.meta.url));
const native = join(root, 'apps/uplink/macos/Runner/KeychainItems.swift');
const skip = process.platform === 'darwin' && spawnSync('xcrun', ['--find', 'swiftc']).status === 0 ? false : 'needs a Mac with Xcode';

let dir, keychain;
function run(command, ...args) {
  const { status, stdout, stderr } = spawnSync(command, args, { encoding: 'utf8' });
  assert.equal(status, 0, command + ' ' + args.join(' ') + '\n' + stdout + stderr);
  return (stdout + stderr).trim();
}
const none = '-25300', refused = '-25244';

/** The program as an app of one identity at `name`: `build` makes the bytes differ, as an update's do. */
function app(name, build) {
  const bundle = join(dir, name), program = join(bundle, 'Contents/MacOS/items');
  rmSync(bundle, { recursive: true, force: true });
  mkdirSync(join(bundle, 'Contents/MacOS'), { recursive: true });
  cpSync(join(dir, 'items'), program);
  writeFileSync(join(bundle, 'Contents/Info.plist'), `<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>test.uplink.items</string><key>CFBundleExecutable</key><string>items</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleVersion</key><string>${build}</string></dict></plist>`);
  run('codesign', '-f', '-s', '-', '-i', 'test.uplink.items', '-r=designated => identifier "test.uplink.items"', bundle);
  return { bundle, hash: run('codesign', '-dvvv', bundle).match(/^CDHash=(\w+)$/m)[1], ask: (what, account) => run(program, what, keychain, account) };
}

before(() => {
  if (skip) return;
  dir = mkdtempSync(join(tmpdir(), 'uplink-mac-keychain-'));
  keychain = join(dir, 'test.keychain-db');
  run('xcrun', 'swiftc', '-swift-version', '5', '-suppress-warnings', '-parse-as-library', native, join(root, 'tool/ci/mac_keychain/items.swift'), '-o', join(dir, 'items'));
  run('security', 'create-keychain', '-p', 'test', keychain);
});
after(() => {
  if (!dir) return;
  spawnSync('security', ['delete-keychain', keychain]);
  rmSync(dir, { recursive: true, force: true });
});

test('a key the app kept under its old name is deleted after the rename', { skip }, () => {
  const old = app('Old Name.app', 1);
  for (const account of ['pairing-key', 'another']) assert.equal(old.ask('add', account), '0');
  const now = app('New Name.app', 2);
  assert.notEqual(now.hash, old.hash);
  // The Mac knows a signed app's updates by its team; these, signed by nobody, are named one by one.
  run('security', 'set-generic-password-partition-list', '-S', `cdhash:${old.hash},cdhash:${now.hash}`, '-s', 'uplink-keychain-test', '-k', 'test', keychain);
  rmSync(old.bundle, { recursive: true });

  assert.equal(now.ask('read', 'pairing-key'), '0', 'it is still the app\'s own to read');
  assert.equal(now.ask('plain', 'pairing-key'), refused, 'what the app met: SecItemDelete alone');
  assert.equal(now.ask('delete', 'pairing-key'), '0');
  assert.equal(now.ask('read', 'pairing-key'), none);
  assert.equal(now.ask('read', 'another'), '0', 'and nothing else went with it');
});

test('a key of the app\'s own is deleted, and one that isn\'t there is said not to be', { skip }, () => {
  const here = app('Here.app', 3);
  assert.equal(here.ask('add', 'own'), '0');
  assert.equal(here.ask('delete', 'own'), '0');
  assert.equal(here.ask('read', 'own'), none);
  assert.equal(here.ask('delete', 'own'), none);
});

test('the Mac app deletes from the Keychain through it alone', () => {
  const channels = readFileSync(join(root, 'apps/uplink/macos/Runner/DeskChannels.swift'), 'utf8');
  assert.match(channels, /KeychainItems\.delete\(q\)/);
  assert.doesNotMatch(channels, /SecItemDelete/);
});
