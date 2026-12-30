#!/usr/bin/env node
/**
 * Copies what the app's tests need of Uplink's contracts from a checkout of github.com/UplinkMessenger/contracts:
 *
 *   node tool/vectors/contracts-fixture.mjs <checkout>           writes the fixtures; commit what it writes
 *   node tool/vectors/contracts-fixture.mjs <checkout> --check   fails if they are not what this would write
 *
 *   test/fixtures/contracts/*-mainnet.json       active deployment records
 *   test/fixtures/contracts/monad-testnet.json   historical deployment record
 *   test/fixtures/contracts/domains.json         the EIP-712 name and version each contract's source gives, and the
 *                                                commit both files came from
 *
 * test/live/ reads them. Run it after a deployment or a change to a contract's domain.
 */
import { execFileSync } from 'node:child_process';
import { mkdirSync, readFileSync, readdirSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const from = process.argv[2];
const check = process.argv.includes('--check');
const stop = (words) => {
  console.error(`contracts-fixture: ${words}`);
  process.exit(1);
};
if (!from || from.startsWith('--')) stop('name a checkout of github.com/UplinkMessenger/contracts');

const git = (...args) => execFileSync('git', ['-C', from, ...args], { encoding: 'utf8' }).trim();
if (git('status', '--porcelain', '--', 'src', 'deployments')) stop(`${from} has uncommitted changes in src or deployments`);

const domains = {};
for (const file of readdirSync(join(from, 'src')).filter((f) => f.endsWith('.sol')).sort()) {
  const found = [...readFileSync(join(from, 'src', file), 'utf8').matchAll(/EIP712\(\s*"([^"]*)"\s*,\s*"([^"]*)"\s*\)/g)];
  if (found.length > 1) stop(`${file} names more than one EIP-712 domain`);
  if (found.length) domains[file] = { name: found[0][1], version: found[0][2] };
}
if (!domains['StardustBridge.sol'] || !domains['StardustBridgeV2.sol']) stop('the bridges name no EIP-712 domain');

const out = join(dirname(fileURLToPath(import.meta.url)), '../..', 'test/fixtures/contracts');
const files = {
  'stardust-mainnet.json': readFileSync(join(from, 'deployments/stardust-mainnet.json'), 'utf8'),
  'services-mainnet.json': readFileSync(join(from, 'deployments/services-mainnet.json'), 'utf8'),
  'monad-testnet.json': readFileSync(join(from, 'deployments/monad-testnet.json'), 'utf8'),
  'domains.json': `${JSON.stringify({ from: 'https://github.com/UplinkMessenger/contracts', commit: git('rev-parse', 'HEAD'), domains }, null, 2)}\n`,
};
mkdirSync(out, { recursive: true });
for (const [name, text] of Object.entries(files)) {
  const at = join(out, name);
  if (!check) writeFileSync(at, text);
  else if (readFileSync(at, 'utf8') !== text) stop(`${name} is not what ${from} gives: run this without --check`);
}
console.log(check ? 'ok the contract fixtures match' : `wrote ${Object.keys(files).join(' and ')}`);
