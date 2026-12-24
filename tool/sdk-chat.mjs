#!/usr/bin/env node
/**
 * Puts the SDK's drop-in chat (sdk's web/) into the site, from a build of it:
 *
 *   node tool/sdk-chat.mjs <sdk>/web/dist     then node tool/build-docs.mjs
 *
 * - website/public/sdk/uplink-chat-<version>-<hash>.js is the one a site's page names, with the file's hash beside it. Named for
 *   what is in it, so it never changes. ONE THAT HAS BEEN LIVE IS NEVER TAKEN AWAY: the site's folder is swapped whole as
 *   it ships, and every page that names it would lose its chat. So the older ones stay here, and none is written over.
 * - website/public/sdk/uplink-chat.js is the same file under the name that moves on.
 * - website/public/sdk/integrity.json supplies the filename and hash to every generated widget example.
 * - Uplink Admin's embed is written in its own repository, from the integrity.json that is live: node tool/widget-script.mjs.
 *
 * A page elsewhere that names the hash needs the header tool/release/deploy-sdk-route.mjs has the box send.
 */
import { readWidget } from './lib/widget_script.mjs';
import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const SDK = join(ROOT, 'website/public', 'sdk');
const fail = (message) => {
  console.error(`x ${message}`);
  process.exit(1);
};

const dist = process.argv[2];
if (!dist) fail('It takes the build: node tool/sdk-chat.mjs <sdk>/web/dist');
const widget = readWidget(dist);
const { version, file, integrity, bytes: script } = widget;
const pinned = join(SDK, file);
if (existsSync(pinned) && !script.equals(readFileSync(pinned))) fail(`website/public/sdk/${file} is here with other contents, and is never written over.`);

writeFileSync(pinned, script);
writeFileSync(join(SDK, 'uplink-chat.js'), script);
writeFileSync(join(SDK, 'integrity.json'), JSON.stringify({ version, file, integrity }, null, 2) + '\n');
console.log(`ok website/public/sdk/${file}, website/public/sdk/uplink-chat.js and integrity.json. Now: node tool/build-docs.mjs, and once the site is deployed, node tool/widget-script.mjs in UplinkMessenger/admin`);
