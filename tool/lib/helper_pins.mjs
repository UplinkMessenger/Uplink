// lib/inbox/helper_pins.g.dart, read and written: the helpers a computer fetches, each held to its SHA-256
// (lib/inbox/helper_store.dart). tool/release-helpers.mjs writes it once a helper is published and served; the
// release scripts read it to leave a pinned helper out of the app (tool/release-mac.mjs).
import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

export const PINS_FILE = 'lib/inbox/helper_pins.g.dart';

const ROW = /^\s*'([a-z0-9-]+\/[a-z0-9-]+)': HelperPin\(file: '([^']+)', version: '([^']+)', sha256: '([0-9a-f]{64})', bytes: (\d+)\),$/;

/** The pins in the file under [root], by `<platform>/<name>`: `{ file, version, sha256, bytes }` each. */
export function readPins(root) {
  const path = join(root, PINS_FILE);
  const pins = {};
  if (!existsSync(path)) return pins;
  for (const line of readFileSync(path, 'utf8').split('\n')) {
    const m = ROW.exec(line);
    if (m) pins[m[1]] = { file: m[2], version: m[3], sha256: m[4], bytes: Number(m[5]) };
  }
  return pins;
}

/** The file's text for [pins], its keys in order so two writes of the same pins are the same file. */
export function pinsText(pins) {
  const rows = Object.keys(pins)
    .sort()
    .map((key) => {
      const p = pins[key];
      if (!/^[a-z0-9-]+\/[a-z0-9-]+$/.test(key) || !/^[0-9a-f]{64}$/.test(p.sha256) || !Number.isInteger(p.bytes) || p.bytes <= 0 || /['\\$\n]/.test(`${p.file}${p.version}`)) {
        throw new Error(`${key} is not a pin: ${JSON.stringify(p)}`);
      }
      return `  '${key}': HelperPin(file: '${p.file}', version: '${p.version}', sha256: '${p.sha256}', bytes: ${p.bytes}),`;
    });
  return `// Written by tool/release-helpers.mjs: the helpers a computer fetches, each held to its SHA-256. Do not edit by hand.
//
// A key is \`<platform>/<name>\` (lib/inbox/helper_store.dart, HelperStore.here): 'mac-arm64/signal'. Empty until the
// helpers are first published apart from the app: with no pin for a helper, the app looks for it beside itself, as it
// always did.
import 'helper_store.dart' show HelperPin;

const Map<String, HelperPin> helperPins = {${rows.length ? `\n${rows.join('\n')}\n` : ''}};
`;
}

export function writePins(root, pins) {
  writeFileSync(join(root, PINS_FILE), pinsText(pins));
}

/**
 * Whether a Mac app leaves [name] out because every Mac that could run it fetches it: pinned for Apple silicon, and
 * for Intel too where the app carried it for both (the Google Messages helper alone).
 */
export function macFetches(pins, name) {
  return Boolean(pins[`mac-arm64/${name}`]) && (name !== 'gm' || Boolean(pins['mac-x64/gm']));
}
