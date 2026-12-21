/**
 * Content-defined chunk maps (UCMAP01) for incremental app updates.
 *
 * Each release artifact gets a small immutable chunk map at `chunks/<artifact-sha256>.ucm`.
 * Clients with a prior package on disk chunk that local file with the exact same FastCDC-32
 * rolling hash, copy matching chunks locally, and fetch only the missing byte ranges from
 * the published artifact via HTTP Range. The assembled artifact is still verified against
 * the signed/expected full-file SHA-256 and size (plus platform code/certificate signing).
 *
 * Binary format (big-endian):
 *   Header (64 bytes):
 *     0..7   ASCII "UCMAP01\n"
 *     8      version = 1 (uint8)
 *     9      algo = 1 (uint8, FastCDC-32 normalized Gear hash + SHA-256)
 *     10     avgBits (uint8, default 16 -> 64 KiB)
 *     11     flags = 0 (uint8)
 *     12..15 minChunk (uint32, default 16384)
 *     16..19 maxChunk (uint32, default 262144)
 *     20..27 fileSize (uint64)
 *     28..31 chunkCount (uint32)
 *     32..63 fileSha256 (32 raw bytes)
 *   Entries (chunkCount * 36 bytes):
 *     0..3   chunkLen (uint32)
 *     4..35  chunkSha256 (32 raw bytes)
 */
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { createHash } from 'node:crypto';
import { closeSync, mkdirSync, openSync, readSync, statSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

export const MAGIC = Buffer.from('UCMAP01\n', 'ascii');
export const VERSION = 1;
export const ALGO_FASTCDC32_SHA256 = 1;
export const HEADER_BYTES = 64;
export const ENTRY_BYTES = 36;
export const MAX_MAP_BYTES = 4 * 1024 * 1024;

export const DEFAULT_MIN_CHUNK = 16384;
export const DEFAULT_AVG_BITS = 16;
export const DEFAULT_MAX_CHUNK = 262144;

let cachedGear = null;

/** Deterministic 256-entry uint32 Gear table derived from SHA-256("uplink-cdc-gear-v1:<0..31>"). */
export function gearTable() {
  if (cachedGear) return cachedGear;
  const table = new Uint32Array(256);
  for (let block = 0; block < 32; block++) {
    const digest = createHash('sha256').update(`uplink-cdc-gear-v1:${block}`).digest();
    for (let i = 0; i < 8; i++) table[block * 8 + i] = digest.readUInt32LE(i * 4);
  }
  cachedGear = table;
  return table;
}

export function validateParams({ minChunk, avgBits, maxChunk }) {
  if (!Number.isInteger(avgBits) || avgBits < 12 || avgBits > 20) {
    throw new Error(`Invalid avgBits: ${avgBits}`);
  }
  const avgChunk = 1 << avgBits;
  if (!Number.isInteger(minChunk) || minChunk < 4096 || minChunk > avgChunk) {
    throw new Error(`Invalid minChunk: ${minChunk}`);
  }
  if (!Number.isInteger(maxChunk) || maxChunk < avgChunk || maxChunk > 4 * 1024 * 1024) {
    throw new Error(`Invalid maxChunk: ${maxChunk}`);
  }
}

/** Finds the next FastCDC-32 cut length in buf[pos .. pos + avail). */
export function nextChunkLength(buf, pos, avail, { minChunk, avgBits, maxChunk }, gear = gearTable()) {
  if (avail <= minChunk) return avail;
  const lim = Math.min(avail, maxChunk);
  const normal = Math.min(lim, 1 << avgBits);
  const maskS = (((1 << (avgBits + 1)) - 1) << (32 - (avgBits + 1))) >>> 0;
  const maskL = (((1 << (avgBits - 1)) - 1) << (32 - (avgBits - 1))) >>> 0;
  let h = 0;
  let i = minChunk - 32;
  for (; i < minChunk - 1; i++) {
    h = ((((h << 1) >>> 0) + gear[buf[pos + i]]) >>> 0);
  }
  for (; i < normal; i++) {
    h = ((((h << 1) >>> 0) + gear[buf[pos + i]]) >>> 0);
    if ((h & maskS) === 0) return i + 1;
  }
  for (; i < lim; i++) {
    h = ((((h << 1) >>> 0) + gear[buf[pos + i]]) >>> 0);
    if ((h & maskL) === 0) return i + 1;
  }
  return lim;
}

/** Streams [filePath] in bounded memory and returns { fileSize, fileSha256, minChunk, avgBits, maxChunk, chunks }. */
export function chunkFile(
  filePath,
  { minChunk = DEFAULT_MIN_CHUNK, avgBits = DEFAULT_AVG_BITS, maxChunk = DEFAULT_MAX_CHUNK } = {},
) {
  validateParams({ minChunk, avgBits, maxChunk });
  const gear = gearTable();
  const size = statSync(filePath).size;
  const fd = openSync(filePath, 'r');
  const fileHash = createHash('sha256');
  const buf = Buffer.allocUnsafe(maxChunk * 2);
  let bufLen = 0;
  let pos = 0;
  let fileOff = 0;
  let offset = 0;
  const chunks = [];

  try {
    while (true) {
      if (bufLen - pos < maxChunk && fileOff < size) {
        if (pos > 0) {
          buf.copy(buf, 0, pos, bufLen);
          bufLen -= pos;
          pos = 0;
        }
        while (bufLen < maxChunk && fileOff < size) {
          const n = readSync(fd, buf, bufLen, buf.length - bufLen, fileOff);
          if (n <= 0) break;
          bufLen += n;
          fileOff += n;
        }
      }
      const avail = bufLen - pos;
      if (avail === 0) break;
      const len = nextChunkLength(buf, pos, avail, { minChunk, avgBits, maxChunk }, gear);
      const slice = buf.subarray(pos, pos + len);
      fileHash.update(slice);
      const sha256 = createHash('sha256').update(slice).digest();
      chunks.push({ offset, length: len, sha256 });
      offset += len;
      pos += len;
    }
  } finally {
    closeSync(fd);
  }

  return {
    fileSize: size,
    fileSha256: fileHash.digest('hex'),
    minChunk,
    avgBits,
    maxChunk,
    chunks,
  };
}

/** Chunks an in-memory Buffer (for tests and small fixtures). */
export function chunkBuffer(
  data,
  { minChunk = DEFAULT_MIN_CHUNK, avgBits = DEFAULT_AVG_BITS, maxChunk = DEFAULT_MAX_CHUNK } = {},
) {
  validateParams({ minChunk, avgBits, maxChunk });
  const buf = Buffer.isBuffer(data) ? data : Buffer.from(data);
  const gear = gearTable();
  const chunks = [];
  let pos = 0;
  while (pos < buf.length) {
    const len = nextChunkLength(buf, pos, buf.length - pos, { minChunk, avgBits, maxChunk }, gear);
    const slice = buf.subarray(pos, pos + len);
    chunks.push({ offset: pos, length: len, sha256: createHash('sha256').update(slice).digest() });
    pos += len;
  }
  return {
    fileSize: buf.length,
    fileSha256: createHash('sha256').update(buf).digest('hex'),
    minChunk,
    avgBits,
    maxChunk,
    chunks,
  };
}

/** Encodes a chunked file descriptor into a binary UCMAP01 Buffer. */
export function encodeChunkMap(map) {
  validateParams(map);
  const out = Buffer.allocUnsafe(HEADER_BYTES + map.chunks.length * ENTRY_BYTES);
  MAGIC.copy(out, 0);
  out.writeUInt8(VERSION, 8);
  out.writeUInt8(ALGO_FASTCDC32_SHA256, 9);
  out.writeUInt8(map.avgBits, 10);
  out.writeUInt8(0, 11);
  out.writeUInt32BE(map.minChunk, 12);
  out.writeUInt32BE(map.maxChunk, 16);
  out.writeBigUInt64BE(BigInt(map.fileSize), 20);
  out.writeUInt32BE(map.chunks.length, 28);
  const fileSha = typeof map.fileSha256 === 'string' ? Buffer.from(map.fileSha256, 'hex') : map.fileSha256;
  if (fileSha.length !== 32) throw new Error('fileSha256 must be 32 bytes');
  fileSha.copy(out, 32);

  let at = HEADER_BYTES;
  let total = 0;
  for (const chunk of map.chunks) {
    if (!Number.isInteger(chunk.length) || chunk.length <= 0 || chunk.length > map.maxChunk) {
      throw new Error(`Invalid chunk length: ${chunk.length}`);
    }
    const sha = typeof chunk.sha256 === 'string' ? Buffer.from(chunk.sha256, 'hex') : chunk.sha256;
    if (sha.length !== 32) throw new Error('chunk sha256 must be 32 bytes');
    out.writeUInt32BE(chunk.length, at);
    sha.copy(out, at + 4);
    at += ENTRY_BYTES;
    total += chunk.length;
  }
  if (total !== map.fileSize) throw new Error(`Chunk lengths sum to ${total}, expected ${map.fileSize}`);
  return out;
}

/** Decodes and strictly validates a binary UCMAP01 Buffer. */
export function decodeChunkMap(raw, { expectedSize, expectedSha256 } = {}) {
  const buf = Buffer.isBuffer(raw) ? raw : Buffer.from(raw);
  if (buf.length < HEADER_BYTES || buf.length > MAX_MAP_BYTES) {
    throw new Error(`Chunk map size out of range: ${buf.length}`);
  }
  if (!buf.subarray(0, 8).equals(MAGIC)) throw new Error('Bad chunk map magic');
  const version = buf.readUInt8(8);
  const algo = buf.readUInt8(9);
  const avgBits = buf.readUInt8(10);
  const flags = buf.readUInt8(11);
  if (version !== VERSION || algo !== ALGO_FASTCDC32_SHA256 || flags !== 0) {
    throw new Error(`Unsupported chunk map header: v=${version} algo=${algo} flags=${flags}`);
  }
  const minChunk = buf.readUInt32BE(12);
  const maxChunk = buf.readUInt32BE(16);
  validateParams({ minChunk, avgBits, maxChunk });
  const fileSizeBig = buf.readBigUInt64BE(20);
  if (fileSizeBig > BigInt(Number.MAX_SAFE_INTEGER)) throw new Error('Chunk map fileSize overflow');
  const fileSize = Number(fileSizeBig);
  const chunkCount = buf.readUInt32BE(28);
  const expectedMapLen = HEADER_BYTES + chunkCount * ENTRY_BYTES;
  if (buf.length !== expectedMapLen) {
    throw new Error(`Chunk map length ${buf.length} does not match ${chunkCount} entries (${expectedMapLen})`);
  }
  const fileSha256 = buf.subarray(32, 64).toString('hex');
  if (expectedSize !== undefined && fileSize !== expectedSize) {
    throw new Error(`Chunk map fileSize ${fileSize} != expected ${expectedSize}`);
  }
  if (expectedSha256 !== undefined && fileSha256 !== String(expectedSha256).toLowerCase()) {
    throw new Error(`Chunk map fileSha256 ${fileSha256} != expected ${expectedSha256}`);
  }

  const chunks = new Array(chunkCount);
  let at = HEADER_BYTES;
  let offset = 0;
  for (let i = 0; i < chunkCount; i++) {
    const length = buf.readUInt32BE(at);
    if (length <= 0 || length > maxChunk) throw new Error(`Invalid chunk ${i} length: ${length}`);
    const sha256 = Buffer.from(buf.subarray(at + 4, at + 36));
    chunks[i] = { offset, length, sha256 };
    offset += length;
    at += ENTRY_BYTES;
  }
  if (offset !== fileSize) throw new Error(`Chunk sum ${offset} != fileSize ${fileSize}`);
  return { version, algo, avgBits, minChunk, maxChunk, fileSize, fileSha256, chunks };
}

const crate = fileURLToPath(new URL('../../native/uplink-update/', import.meta.url));
let generator;

// Build once per release process. Cargo checks freshness against the pinned
// sources and lockfile. A broken generator must stop publication.
export function nativeChunkMap(filePath) {
  if (!generator) {
    // The CLI runs here even when the package is cross-compiled. Let Cargo
    // report the actual target-specific executable, including its OS suffix.
    const output = execFileSync('cargo', [
      'build', '--locked', '--release', '--bin', 'uplink-update', '--target-dir', 'target',
      '--target', 'host-tuple', '--message-format=json-render-diagnostics',
    ], { cwd: crate, encoding: 'utf8', stdio: ['ignore', 'pipe', 'inherit'] });
    for (const line of output.trim().split('\n')) {
      const message = JSON.parse(line);
      if (message.reason === 'compiler-artifact' && message.target.name === 'uplink-update' && message.executable) {
        generator = message.executable;
        break;
      }
    }
    if (!generator) throw new Error('Cargo did not report the uplink-update executable');
  }
  return execFileSync(generator, [filePath], { maxBuffer: MAX_MAP_BYTES });
}

/**
 * Generates and writes `<outDir>/chunks/<artifact-sha256>.ucm` for [filePath].
 * Returns metadata suitable for publishing and embedding in the release feed as `chunks`.
 */
export function writeChunkMap(filePath, outDir) {
  const encoded = nativeChunkMap(filePath);
  const chunked = decodeChunkMap(encoded, { expectedSize: statSync(filePath).size });
  const fileName = `${chunked.fileSha256}.ucm`;
  const dir = join(outDir, 'chunks');
  mkdirSync(dir, { recursive: true });
  const path = join(dir, fileName);
  writeFileSync(path, encoded);
  const sha256 = createHash('sha256').update(encoded).digest('hex');
  return {
    path,
    fileName,
    url: `chunks/${fileName}`,
    bytes: encoded.length,
    sha256,
    chunkCount: chunked.chunks.length,
    fileSize: chunked.fileSize,
    fileSha256: chunked.fileSha256,
    feed: { url: `chunks/${fileName}`, bytes: encoded.length, sha256 },
  };
}

/** Remote shell lines to verify and atomically place staged chunk maps into `${releaseDir}/chunks/`. */
export function remoteInstallChunkMaps(maps, stageDir, releaseDir) {
  if (!maps.length) return '';
  return [
    `$SUDO mkdir -p ${releaseDir}/chunks`,
    `$SUDO chmod 755 ${releaseDir}/chunks`,
    ...maps.map((m) => [
      `[ "$(sha256sum ${stageDir}/chunks/${m.fileName} | cut -d' ' -f1)" = "${m.sha256}" ] || { echo "x chunk map ${m.fileName} arrived changed"; exit 1; }`,
      `$SUDO install -m 644 -o root -g root ${stageDir}/chunks/${m.fileName} ${releaseDir}/chunks/.${m.fileName}.new`,
      `$SUDO mv -f ${releaseDir}/chunks/.${m.fileName}.new ${releaseDir}/chunks/${m.fileName}`,
    ].join('\n')),
  ].join('\n');
}
