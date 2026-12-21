#!/usr/bin/env node
/**
 * Builds apps/website/src/hero-automod/places.json: which country each time zone is in, for the home page chat's "Hello, from
 * Canada." From the system's copy of the time zone database (public domain), its old names for a zone too.
 *
 *   node tool/build-hero-places.mjs
 */
import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..'), from = '/usr/share/zoneinfo';
const zones = {};
for (const line of readFileSync(join(from, 'zone.tab'), 'utf8').split('\n')) {
  const [code, , zone] = line.split('\t');
  if (zone && !line.startsWith('#')) zones[zone.trim()] = code;
}
const links = readFileSync(join(from, 'tzdata.zi'), 'utf8').split('\n').filter((l) => l.startsWith('L ')).map((l) => l.split(' ').slice(1));
// An old name is its zone's country, either way round: the database keeps some countries' own zones as links.
for (let more = true; more;) {
  more = false;
  for (const [to, old] of links) if (!zones[old] && zones[to] && !/^(Etc\/|GMT|UTC|UCT|Zulu|Universal|Greenwich|[A-Z]{3}(\d[A-Z]{3})?$)/.test(old)) { zones[old] = zones[to]; more = true; }
}
const by = {};
for (const z of Object.keys(zones).sort()) (by[zones[z]] ??= []).push(z);
writeFileSync(join(root, 'apps/website/src', 'hero-automod', 'places.json'), JSON.stringify(by) + '\n');
console.log(`${Object.keys(by).length} countries, ${Object.keys(zones).length} zones`);
