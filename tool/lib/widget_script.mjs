// Admin and the website must offer the same immutable, cross-origin script.
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';

export function readWidget(dir) {
  const { version, file, integrity } = JSON.parse(readFileSync(join(dir, 'integrity.json'), 'utf8'));
  if (!/^uplink-chat-[0-9A-Za-z.-]+-[0-9a-f]{12}\.js$/.test(file)) throw Error('Invalid pinned widget filename');
  const bytes = readFileSync(join(dir, file));
  const digest = createHash('sha256').update(bytes).digest('hex').slice(0, 12);
  if (!/^\d+\.\d+\.\d+(?:-[\w.-]+)?$/.test(version) || file !== 'uplink-chat-' + version + '-' + digest + '.js') {
    throw Error('Widget filename does not match the version and contents');
  }
  if ('sha384-' + createHash('sha384').update(bytes).digest('base64') !== integrity) throw Error('Widget hash mismatch');
  if (!bytes.equals(readFileSync(join(dir, 'uplink-chat.js')))) throw Error('Widget alias differs from pinned file');
  return { version, file, integrity, bytes };
}

export function scriptTag({ file, integrity }, framework) {
  const attrs = 'src="https://satellite.im/sdk/' + file + '" integrity="' + integrity + '"';
  if (framework === 'next') return '<Script ' + attrs + ' crossOrigin="anonymous"></Script>';
  if (framework) throw Error('Unknown widget framework ' + framework);
  return '<script ' + attrs + ' crossorigin="anonymous" defer></script>';
}
