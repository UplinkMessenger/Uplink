// The chunk maps that let an update fetch only the parts that changed (tool/lib/update_chunks.mjs). The Rust code in
// native/uplink-update must write the same bytes, so this needs cargo. Run with node --test.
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
  chunkBuffer,
  chunkFile,
  decodeChunkMap,
  encodeChunkMap,
  gearTable,
  nativeChunkMap,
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

test('FastCDC-32 and UCMAP01 match the cross-language golden vector', t => {
  const dir = mkdtempSync(join(tmpdir(), 'ucm-golden-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));

  const data = deterministicBytes(200000);
  const path = join(dir, 'fixture.bin');
  writeFileSync(path, data);

  const fromBuf = chunkBuffer(data);
  const fromFile = chunkFile(path);
  const encoded = encodeChunkMap(fromBuf);
  const encodedFile = encodeChunkMap(fromFile);

  assert.equal(gearTable()[0], 5797898);
  assert.equal(gearTable()[255], 3360335779);
  assert.deepEqual(encoded, encodedFile);
  assert.deepEqual(nativeChunkMap(path), encoded);
  assert.equal(fromBuf.fileSha256, '963f21c518dd9b178077d6e9124a0a716d9b3b7115f994ee8eaf2c5f18c16652');
  assert.deepEqual(fromBuf.chunks.map(c => c.length), [72931, 39793, 68919, 18357]);
  assert.equal(encoded.length, 208);
  assert.equal(
    createHash('sha256').update(encoded).digest('hex'),
    '1c3ec3f7479a8838d7ad41d960a4558c365d6ee06f29243449dbe5df53e119db',
  );

  const decoded = decodeChunkMap(encoded, {
    expectedSize: data.length,
    expectedSha256: fromBuf.fileSha256,
  });
  assert.equal(decoded.fileSize, data.length);
  assert.equal(decoded.fileSha256, fromBuf.fileSha256);
  assert.deepEqual(decoded.chunks.map(c => c.length), [72931, 39793, 68919, 18357]);
});

test('the generator runs on the host even when Cargo defaults to cross-compilation', () => {
  const result = spawnSync(process.execPath, ['--input-type=module', '--eval', `
    import { nativeChunkMap } from './tool/lib/update_chunks.mjs';
    process.stdout.write(nativeChunkMap('native/uplink-update/Cargo.toml'));
  `], {
    cwd: ROOT,
    env: { ...process.env, CARGO_BUILD_TARGET: 'aarch64-linux-android' },
  });
  assert.equal(result.status, 0, result.stderr.toString());
  assert.deepEqual(result.stdout, encodeChunkMap(chunkFile(join(ROOT, 'native/uplink-update/Cargo.toml'))));
});

test('Rust emits the original wire format across cut and buffer boundaries', t => {
  const dir = mkdtempSync(join(tmpdir(), 'ucm-parity-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const path = join(dir, 'résumé 1.apk');
  for (const size of [0, 1, 16384, 16385, 65536, 262144, 524289, 4194305]) {
    const data = deterministicBytes(size);
    writeFileSync(path, data);
    assert.deepEqual(nativeChunkMap(path), encodeChunkMap(chunkBuffer(data)), 'size ' + size);
  }
  writeFileSync(path, Buffer.alloc(1048576));
  assert.deepEqual(nativeChunkMap(path), encodeChunkMap(chunkFile(path)));
});

test('decodeChunkMap rejects corrupt, truncated, mismatched, or out-of-bounds maps', () => {
  const data = deterministicBytes(200000);
  const map = chunkBuffer(data);
  const valid = encodeChunkMap(map);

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
  const dir = mkdtempSync(join(tmpdir(), 'ucm-reuse-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));

  // Build v1 (2 MiB) and v2 where 128 KiB is inserted in the middle, shifting everything after it.
  const head = deterministicBytes(900 * 1024, 0x11111111);
  const middleOld = deterministicBytes(120 * 1024, 0x22222222);
  const middleNew = deterministicBytes(180 * 1024, 0x33333333);
  const tail = deterministicBytes(980 * 1024, 0x44444444);

  const v1 = Buffer.concat([head, middleOld, tail]);
  const v2 = Buffer.concat([head, middleNew, tail]);
  const v1Path = join(dir, 'v1.bin');
  const v2Path = join(dir, 'v2.bin');
  writeFileSync(v1Path, v1);
  writeFileSync(v2Path, v2);

  const base = chunkFile(v1Path);
  const target = chunkFile(v2Path);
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
