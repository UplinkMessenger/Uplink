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
import { mkdirSync, statSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

export const MAGIC = Buffer.from('UCMAP01\n', 'ascii');
export const VERSION = 1;
export const ALGO_FASTCDC32_SHA256 = 1;
export const HEADER_BYTES = 64;
export const ENTRY_BYTES = 36;
export const MAX_MAP_BYTES = 4 * 1024 * 1024;

function validateParams({ minChunk, avgBits, maxChunk }) {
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

const core = fileURLToPath(new URL('../../native/core/', import.meta.url));
let program;

/** The map of the file at [path], by the program that is in the core for it (native/core/src/bin/update_map.rs). */
export function chunkMap(path) {
  if (!program) {
    // Built once a release, for this computer, whatever the package is for: cargo says where it put it.
    const said = execFileSync('cargo', [
      'build', '--quiet', '--locked', '--release', '--bin', 'update_map',
      '--target', 'host-tuple', '--message-format=json-render-diagnostics',
    ], { cwd: core, encoding: 'utf8', stdio: ['ignore', 'pipe', 'inherit'] });
    program = said.trim().split('\n').map((line) => JSON.parse(line)).find((m) => m.target?.name === 'update_map' && m.executable)?.executable;
    if (!program) throw new Error('Cargo did not say where update_map is');
  }
  return execFileSync(program, [path], { maxBuffer: MAX_MAP_BYTES });
}

/**
 * Generates and writes `<outDir>/chunks/<artifact-sha256>.ucm` for [filePath].
 * Returns metadata suitable for publishing and embedding in the release feed as `chunks`.
 */
export function writeChunkMap(filePath, outDir) {
  const encoded = chunkMap(filePath);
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
