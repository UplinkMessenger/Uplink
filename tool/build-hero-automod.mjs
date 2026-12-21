#!/usr/bin/env node
/**
 * Builds apps/website/public/hero-automod.js, what the home page's chat lets be written and shown, from apps/website/src/hero-automod/main.mjs
 * and the SDK's automod (js/src/automod.ts in UplinkMessenger/sdk).
 *
 *   UPLINK_SDK=<a checkout of sdk> node tool/build-hero-automod.mjs
 *
 * esbuild is the hero's (build/hero3d, from tool/build-hero3d.mjs).
 */
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const sdk = process.env.UPLINK_SDK;
if (!sdk) throw new Error('say where sdk is checked out: UPLINK_SDK=<folder>');
const esbuild = await import(pathToFileURL(join(root, 'build', 'hero3d', 'node_modules', 'esbuild', 'lib', 'main.js')).href);
await esbuild.build({
  entryPoints: [join(root, 'apps/website/src', 'hero-automod', 'main.mjs')],
  outfile: join(root, 'apps/website/public', 'hero-automod.js'),
  alias: { 'uplink-sdk-automod': join(sdk, 'js', 'src', 'automod.ts') },
  bundle: true, minify: true, format: 'iife', target: 'es2022', legalComments: 'none',
  banner: { js: '// The home page chat\'s automod: built by tool/build-hero-automod.mjs from apps/website/src/hero-automod and sdk (MIT).' },
});
