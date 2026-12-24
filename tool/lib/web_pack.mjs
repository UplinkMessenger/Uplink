// Compresses the files of a web build ahead of time, a .br and a .gz beside each, for the relay to send as they are.
// tool/build/build-web.mjs keeps the results in build/web-compression, so an unchanged file is not packed again.
import { createHash, randomUUID } from 'node:crypto';
import { mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { join, relative } from 'node:path';
import { promisify } from 'node:util';
import { brotliCompress, brotliDecompressSync, constants, gzip, gunzipSync } from 'node:zlib';

const brotli = promisify(brotliCompress);
const zip = promisify(gzip);
const packable = /\.(js|mjs|wasm|json|html|css|ttf|otf|svg|map|txt|bin|frag|arb|tsv)$|\/NOTICES$/;

// Keep the encodings outside the served tree. A cache hit must decode to the
// current bytes, including for incompressible files which ship unencoded.
export async function packWeb(out, files, cache) {
  mkdirSync(cache, { recursive: true });
  const queue = files.values();
  const sizes = new Map();
  let hits = 0, built = 0;
  async function worker() {
    for (const file of queue) {
      const name = relative(out, file).replaceAll('\\', '/');
      const bytes = readFileSync(file);
      const size = { raw: bytes.length, sent: bytes.length };
      sizes.set(name, size);
      if (!packable.test('/' + name) || bytes.length < 1024) continue;
      const hash = createHash('sha256').update(bytes).digest('hex');
      const key = join(cache, 'br11-gz9-' + hash);
      const checked = (ext, decode) => {
        try {
          const encoded = readFileSync(key + ext);
          return decode(encoded, { maxOutputLength: bytes.length }).equals(bytes) ? encoded : null;
        } catch { return null; }
      };
      const save = (ext, data) => {
        const temp = key + '.' + randomUUID();
        writeFileSync(temp, data);
        renameSync(temp, key + ext);
      };
      let br = checked('.br', brotliDecompressSync);
      if (br) hits++;
      else {
        built++;
        br = await brotli(bytes, { params: { [constants.BROTLI_PARAM_QUALITY]: 11, [constants.BROTLI_PARAM_SIZE_HINT]: bytes.length } });
        save('.br', br);
      }
      if (br.length >= bytes.length * 0.95) continue;
      let gz = checked('.gz', gunzipSync);
      if (!gz) {
        gz = await zip(bytes, { level: 9 });
        save('.gz', gz);
      }
      writeFileSync(file + '.br', br);
      writeFileSync(file + '.gz', gz);
      size.sent = br.length;
    }
  }
  await Promise.all([worker(), worker(), worker()]);
  return { sizes, hits, built };
}
