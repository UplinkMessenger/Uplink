// The chunk maps that let an update fetch only the parts that changed (tool/lib/update_chunks.mjs), made by the core
// (native/core), so this needs cargo. Run with node --test.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import {
  HEADER_BYTES,
  MAX_MAP_BYTES,
  chunkMap,
  decodeChunkMap,
  remoteInstallChunkMaps,
  writeChunkMap,
} from '../lib/update_chunks.mjs';
import { verifyFeed } from '../lib/release_record.mjs';

const ROOT = fileURLToPath(new URL('../../', import.meta.url));

function deterministicBytes(length, seed = 0x12345678) {
  const out = Buffer.alloc(length);
  let s = seed >>> 0;
  for (let i = 0; i < length; i++) {
    s = (Math.imul(s, 1664525) + 1013904223) >>> 0;
    out[i] = s >>> 24;
  }
  return out;
}

/** The map of [data], as of a package in a file. */
function mapOf(data, t) {
  const dir = mkdtempSync(join(tmpdir(), 'ucm-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const path = join(dir, 'résumé 1.apk');
  writeFileSync(path, data);
  return chunkMap(path);
}

const hex = (bytes) => createHash('sha256').update(bytes).digest('hex');

test('a map has the bytes every app out there reads', t => {
  const data = deterministicBytes(200000);
  const encoded = mapOf(data, t);
  assert.equal(encoded.length, 208);
  assert.equal(hex(encoded), '1c3ec3f7479a8838d7ad41d960a4558c365d6ee06f29243449dbe5df53e119db');

  const decoded = decodeChunkMap(encoded, { expectedSize: data.length, expectedSha256: hex(data) });
  assert.equal(decoded.fileSize, data.length);
  assert.equal(decoded.fileSha256, '963f21c518dd9b178077d6e9124a0a716d9b3b7115f994ee8eaf2c5f18c16652');
  assert.deepEqual(decoded.chunks.map(c => c.length), [72931, 39793, 68919, 18357]);
});

test('so it does at the edges of chunks and of what is read at once', t => {
  const maps = [0, 1, 16384, 16385, 65536, 262144, 524289, 4194305].map(size => mapOf(deterministicBytes(size), t));
  // As the JavaScript wrote them that made the maps until 2026-12-25.
  assert.equal(hex(Buffer.concat([...maps, mapOf(Buffer.alloc(1048576), t)])), 'a68af7d444bd72466d6c1d9c376edcf2f323eb422a850172d2616ad1ac6c1744');
});

test('the program is for this computer even when Cargo builds for another', () => {
  const result = spawnSync(process.execPath, ['--input-type=module', '--eval', `
    import { chunkMap } from './tool/lib/update_chunks.mjs';
    process.stdout.write(chunkMap('native/core/Cargo.toml'));
  `], {
    cwd: ROOT,
    env: { ...process.env, CARGO_BUILD_TARGET: 'aarch64-linux-android' },
  });
  assert.equal(result.status, 0, result.stderr.toString());
  assert.deepEqual(result.stdout, chunkMap(join(ROOT, 'native/core/Cargo.toml')));
});

test('decodeChunkMap rejects corrupt, truncated, mismatched, or out-of-bounds maps', t => {
  const data = deterministicBytes(200000);
  const valid = mapOf(data, t);

  // Truncated
  assert.throws(() => decodeChunkMap(valid.subarray(0, HEADER_BYTES - 1)));
  assert.throws(() => decodeChunkMap(valid.subarray(0, valid.length - 1)));
  // Bad magic
  const badMagic = Buffer.from(valid);
  badMagic[0] = 0x00;
  assert.throws(() => decodeChunkMap(badMagic), /magic/i);
  // Unsupported version / algo / flags
  for (const offset of [8, 9, 11]) {
    const mutated = Buffer.from(valid);
    mutated[offset] = 99;
    assert.throws(() => decodeChunkMap(mutated), /header/i);
  }
  // Bad avgBits / minChunk / maxChunk
  const badBits = Buffer.from(valid);
  badBits[10] = 5;
  assert.throws(() => decodeChunkMap(badBits), /avgBits/i);
  // Mismatched expected size or hash
  assert.throws(() => decodeChunkMap(valid, { expectedSize: data.length + 1 }), /fileSize/i);
  assert.throws(() => decodeChunkMap(valid, { expectedSha256: '0'.repeat(64) }), /fileSha256/i);
  // Chunk length sum mismatch
  const badLen = Buffer.from(valid);
  badLen.writeUInt32BE(72932, HEADER_BYTES);
  assert.throws(() => decodeChunkMap(badLen), /sum/i);
  // Zero chunk length
  const zeroLen = Buffer.from(valid);
  zeroLen.writeUInt32BE(0, HEADER_BYTES);
  assert.throws(() => decodeChunkMap(zeroLen), /length/i);
  // Oversized buffer
  assert.throws(() => decodeChunkMap(Buffer.alloc(MAX_MAP_BYTES + 1)), /range/i);
});

test('writeChunkMap creates immutable chunks/<sha256>.ucm, valid remote shell script, and compatible feed', t => {
  const dir = mkdtempSync(join(tmpdir(), 'ucm-write-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));

  const payload = deterministicBytes(400000, 0xabcdef01);
  const artifact = join(dir, 'ghost-messaging-linux.deb');
  writeFileSync(artifact, payload);

  const written = writeChunkMap(artifact, dir);
  assert.equal(written.url, `chunks/${written.fileSha256}.ucm`);
  assert.equal(written.fileName, `${written.fileSha256}.ucm`);
  assert.equal(existsSync(written.path), true);
  assert.equal(readFileSync(written.path).length, written.bytes);
  assert.equal(createHash('sha256').update(readFileSync(written.path)).digest('hex'), written.sha256);

  const shell = remoteInstallChunkMaps([written], '/tmp/stage', '/opt/ghost-sms-release');
  const syntax = spawnSync('sh', ['-n'], { input: shell });
  assert.equal(syntax.status, 0, String(syntax.stderr));
  assert.match(shell, /mkdir -p \/opt\/ghost-sms-release\/chunks/);
  assert.match(shell, /sha256sum/);

  // Existing feed verification must accept the optional chunks field without breaking.
  const record = { version: '0.15.14', build: 331, runs: { linux: '999' }, feeds: {} };
  const feed = {
    version: '0.15.14',
    versionCode: 331,
    run: 999,
    url: 'ghost-messaging-linux.deb',
    bytes: payload.length,
    sha256: written.fileSha256,
    chunks: written.feed,
    tar: {
      url: 'ghost-messaging-linux-x64.tar.gz',
      bytes: payload.length,
      sha256: written.fileSha256,
      chunks: written.feed,
    },
  };
  assert.equal(verifyFeed(record, 'linux', feed), true);
});

test('content-defined chunking preserves high reuse across shifted edits', t => {
  // Build v1 (2 MiB) and v2 where 128 KiB is inserted in the middle, shifting everything after it.
  const head = deterministicBytes(900 * 1024, 0x11111111);
  const middleOld = deterministicBytes(120 * 1024, 0x22222222);
  const middleNew = deterministicBytes(180 * 1024, 0x33333333);
  const tail = deterministicBytes(980 * 1024, 0x44444444);

  const v1 = Buffer.concat([head, middleOld, tail]);
  const v2 = Buffer.concat([head, middleNew, tail]);
  const base = decodeChunkMap(mapOf(v1, t));
  const target = decodeChunkMap(mapOf(v2, t));
  const baseHashes = new Set(base.chunks.map(c => `${c.length}:${c.sha256.toString('hex')}`));
  let reused = 0;
  for (const c of target.chunks) {
    if (baseHashes.has(`${c.length}:${c.sha256.toString('hex')}`)) reused += c.length;
  }
  const ratio = reused / v2.length;
  assert.ok(ratio > 0.75, `Expected >75% reuse across shifted edit, got ${(ratio * 100).toFixed(1)}%`);
});

test('release scripts publish chunk maps and Caddy routes expose /chunks/*', () => {
  for (const rel of [
    'tool/release/release.mjs',
    'tool/release/release-mac.mjs',
    'tool/release/release-windows.mjs',
    'tool/release/release-linux.mjs',
  ]) {
    const src = readFileSync(join(ROOT, rel), 'utf8');
    assert.match(src, /writeChunkMap/, `${rel} must build chunk maps`);
    assert.match(src, /remoteInstallChunkMaps/, `${rel} must publish chunk maps to the box`);
    assert.match(src, /chunks\//, `${rel} must upload staged chunk maps`);
  }
  assert.match(readFileSync(join(ROOT, 'tool/release/deploy-site.mjs'), 'utf8'), /\/chunks\/\*/);
  assert.match(readFileSync(join(ROOT, 'tool/release/deploy-release-paths.mjs'), 'utf8'), /\/chunks\/\*/);
});
