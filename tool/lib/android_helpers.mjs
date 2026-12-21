// The networks' helpers for Android, built with a release and fetched by the app (lib/inbox/helper_store.dart).
import { createHash } from 'node:crypto';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { sourceVersion } from './helper_pins.mjs';

const names = ['signal', 'whatsapp', 'matrix', 'messenger', 'instagram', 'discord', 'twitter', 'slack', 'tdjson'];

/** Each helper built in [root]'s build folder: its file, and what the app is to hold it to. */
export function androidHelpers(root) {
  return names.filter((name) => name === 'tdjson' || existsSync(join(root, 'native/bridges', name, 'SOURCE_URL'))).map((name) => {
    const file = name === 'tdjson' ? 'libtdjson.so' : `lib${name}sidecar.so`;
    const path = join(root, 'build', name === 'tdjson' ? 'tdlib/android/arm64-v8a' : `${name}-sidecar/android`, file);
    const data = readFileSync(path);
    if (data.readUInt32BE(0) !== 0x7f454c46 || data.readUInt16LE(18) !== 183) throw new Error(`${file} is not an ARM64 library`);
    // The phone gets this one file: a library that is not Android's own would be missing there.
    if (data.includes('libc++_shared.so')) throw new Error(`${file} needs libc++_shared.so, which no phone has`);
    const version = sourceVersion(root, name);
    if (!version) throw new Error(`Can't tell the version of ${name}'s source`);
    return { name, file, path, version, sha256: createHash('sha256').update(data).digest('hex'), bytes: data.length };
  });
}

/** What tells the build of them (androidPins, lib/inbox/helper_store.dart). */
export const helpersDefine = (helpers) =>
  '--dart-define=UPLINK_ANDROID_HELPERS=' + helpers.map((h) => [h.name, h.file, h.version, h.sha256, h.bytes].join(':')).join(',');
