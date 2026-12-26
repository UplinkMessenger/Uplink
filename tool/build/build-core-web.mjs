#!/usr/bin/env node
/**
 * The core for a browser: native/core as WebAssembly, put in web/ with the worker that runs a second copy of it
 * (native/core/web/uplink_core.js). native/core/dart/hook/build.dart builds it for every other system.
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

/** Builds it, puts it and its worker in each of [folders], and gives its size. */
export function buildCoreForWeb(folders = ['web']) {
  const run = (cmd, args) => {
    if (spawnSync(cmd, args, { cwd: crate, stdio: ['ignore', 'inherit', 'inherit'] }).status !== 0) throw new Error(`${cmd} ${args.join(' ')} failed in native/core.`);
  };
  run('rustup', ['target', 'add', target]);
  run('cargo', ['build', '--quiet', '--release', '--locked', '--lib', '--target', target]);
  const built = join(crate, 'target', target, 'release/uplink_core.wasm');
  for (const folder of folders) {
    copyFileSync(built, join(ROOT, folder, 'uplink_core.wasm'));
    copyFileSync(join(crate, 'web/uplink_core.js'), join(ROOT, folder, 'uplink_core.js'));
  }
  return statSync(built).size;
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  console.log(`uplink_core.wasm: ${buildCoreForWeb(process.argv.includes('--tests') ? ['web', 'test/browser'] : ['web'])} bytes.`);
}
