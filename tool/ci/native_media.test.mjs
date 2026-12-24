// Holds the list of media libraries the app ships (tool/ci/security/native.json) to what native/media builds: the same
// versions and sources, and no GPL parts. Run with node --test tool/ci/native_media.test.mjs.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

const root = new URL('../../', import.meta.url);
const read = file => readFileSync(new URL(file, root), 'utf8');
const { inputs, libraries } = JSON.parse(read('tool/ci/security/native.json'));
const sources = JSON.parse(read('native/media/sources.json'));

test('the native inventory covers each pinned player and its production inputs', () => {
  for (const file of ['native/media/sources.json', 'native/media/media_kit_libs_windows_video/windows/prepare.cmake']) {
    assert.equal(createHash('sha256').update(read(file)).digest('hex'), inputs[file]);
  }
  for (const [name, source] of Object.entries(sources)) {
    assert.match(source.sha256, /^[a-f0-9]{64}$/, name);
    assert.match(source.url, /^https:\/\//, name);
  }
  const lock = read('pubspec.lock');
  for (const os of ['windows', 'android', 'macos']) {
    const name = 'media_kit_libs_' + os + '_video';
    const path = 'native/media/' + name;
    const version = /^version: (.+)$/m.exec(read(path + '/pubspec.yaml'))[1];
    const entry = lock.split('  ' + name + ':\n')[1].split(/\n  \w/)[0];
    assert.ok(entry.includes('path: "' + path + '"'));
    assert.ok(entry.includes('version: "' + version + '"'));
    const pinned = libraries.filter(lib => lib.in.includes(name + ' ' + version));
    for (const dep of ['FFmpeg', 'mpv', 'FreeType', 'HarfBuzz', 'libxml2', 'dav1d', 'FriBidi', 'libass', 'libplacebo']) {
      const rows = pinned.filter(lib => lib.name === dep);
      assert.equal(rows.length, 1, os + ' ' + dep);
      assert.match(rows[0].commit, /^[a-f0-9]{40}$/);
      if (os === 'windows') continue;
      const tag = rows[0].version.replace(/^VER-/, '').replace(/^[nv]/, '').replaceAll('-', '.');
      const source = sources[dep.toLowerCase()];
      assert.equal(source.version, dep === 'libxml2' ? rows[0].commit : tag, dep);
    }
    if (os !== 'windows') {
      const config = read('native/media/build-' + os + '-arch.sh');
      assert.match(config, /-Dgpl=false/);
      const flags = os === 'macos' ? config : read('native/media/android/ffmpeg-options');
      assert.match(flags, /--disable-gpl/);
      assert.match(flags, /--disable-nonfree/);
    }
  }
});
