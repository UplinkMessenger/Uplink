#!/usr/bin/env node
/**
 * The core for a browser: native/core as WebAssembly, in web/uplink_core.wasm, where the app and its worker fetch it
 * (lib/core/door_web.dart, web/uplink_core.js). hook/build.dart builds it for every other system.
 *
 *   node tool/build/build-core-web.mjs              before `flutter run -d chrome -t lib/web/main.dart`
 *   node tool/build/build-core-web.mjs --tests      and beside the tests that run in a browser (test/browser)
 *
 * tool/build/build-web.mjs and tool/ci/browser_tests.dart run it themselves.
 */
import { spawnSync } from 'node:child_process';
import { copyFileSync, statSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = fileURLToPath(new URL('../../', import.meta.url));
const crate = join(ROOT, 'native/core');
const target = 'wasm32-unknown-unknown';

/** Builds it, and gives its size. */
export function buildCoreForWeb() {
  const run = (cmd, args) => {
    if (spawnSync(cmd, args, { cwd: crate, stdio: ['ignore', 'inherit', 'inherit'] }).status !== 0) throw new Error(`${cmd} ${args.join(' ')} failed in native/core.`);
  };
  run('rustup', ['target', 'add', target]);
  run('cargo', ['build', '--quiet', '--release', '--locked', '--lib', '--target', target]);
  const built = join(crate, 'target', target, 'release/uplink_core.wasm');
  copyFileSync(built, join(ROOT, 'web/uplink_core.wasm'));
  return statSync(built).size;
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  console.log(`web/uplink_core.wasm: ${buildCoreForWeb()} bytes.`);
  if (process.argv.includes('--tests')) {
    for (const file of ['uplink_core.wasm', 'uplink_core.js']) copyFileSync(join(ROOT, 'web', file), join(ROOT, 'test/browser', file));
  }
}
