#!/usr/bin/env node
// Moves the relays that are already set up to this checkout's build (tool/lib/relay_rollout.mjs), never their settings.
// The hosts are listed in ~/.config/uplink/relays.tsv. tool/release/deploy-relay.mjs sends the settings.
// Check by default. --deploy rolls the regions, --deploy --primary rolls Seattle alone.
import { execFile } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { isIP } from 'node:net';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { setTimeout as sleep } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';
import { parseArgs } from 'node:util';
import { loadEnv, openBox } from '../lib/box.mjs';
import { bounded, inspect, relayProgram, retryTransfer, rollOut } from '../lib/relay_rollout.mjs';

const { values } = parseArgs({ options: {
  deploy: { type: 'boolean' }, primary: { type: 'boolean' }, restart: { type: 'boolean' },
  batch: { type: 'string', default: '2' }, canary: { type: 'string' },
} });
const batch = Number(values.batch);
if (![1, 2, 3].includes(batch)) throw new Error('--batch must be 1, 2 or 3');
const root = fileURLToPath(new URL('../../', import.meta.url));
const config = join(homedir(), '.config', 'uplink');
const lines = readFileSync(join(config, 'relays.tsv'), 'utf8').trim().split(/\r?\n/);
const regions = lines.slice(1).map(row => {
  const [code, , ip] = row.split('\t');
  if (!/^[a-z]{3}$/.test(code) || code === 'sea' || !isIP(ip)) throw new Error('Invalid region in relays.tsv');
  return { code, ip };
});
const codes = ['sea', ...regions.map(h => h.code)];
if (!regions.length || new Set(codes).size !== codes.length || new Set(regions.map(h => h.ip)).size !== regions.length) throw new Error('Check relays.tsv for missing or duplicate hosts');
const hosts = values.primary ? [{ code: 'sea' }] : regions;
if (values.canary && !hosts.some(h => h.code === values.canary)) throw new Error('Unknown --canary');
const box = values.primary ? openBox(loadEnv()) : null;
const domain = code => (code === 'sea' ? '' : code + '.') + 'deepspaceshipping.co';
async function healthy(group, recovering = false) {
  const until = Date.now() + (recovering ? 120000 : 0);
  for (;;) {
    try {
      await bounded(group, 6, async ({ code }) => {
        const response = await fetch('https://' + domain(code) + '/mesh', { cache: 'no-store', signal: AbortSignal.timeout(10000) });
        if (!response.ok) throw new Error(code + ' status ' + response.status);
        const { url, links } = await response.json();
        const up = new Set(links.filter(l => l.up === true).map(l => l.url));
        const hub = c => 'wss://' + domain(c) + '/hub';
        if (url !== hub(code) || codes.some(c => c !== code && !up.has(hub(c)))) throw new Error(code + ' mesh incomplete');
      });
      console.log('Healthy mesh:', group.map(h => h.code).join(' '));
      return;
    } catch (err) {
      if (Date.now() >= until) throw err;
      await sleep(5000);
    }
  }
}
function run(host, script, input) {
  if (box) {
    const result = box.exec(script, { input, stdio: ['pipe', 'pipe', 'inherit'] });
    if (result.status) throw new Error('Seattle failed the relay check');
    return result.stdout.toString();
  }
  const transfer = () => new Promise((resolve, reject) => {
    const ssh = execFile('ssh', ['-o', 'BatchMode=yes', '-o', 'IdentitiesOnly=yes', '-o', 'ConnectTimeout=20',
      '-o', 'ServerAliveInterval=15', '-o', 'ServerAliveCountMax=3',
      '-o', 'StrictHostKeyChecking=yes', '-i', join(config, 'relays_ed25519'), 'root@' + host.ip, script],
    { timeout: input ? 300000 : 180000 }, (error, stdout) => {
      if (error) reject(Object.assign(new Error(host.code + ' failed SSH or a service check, exit ' + error.code), { code: error.code }));
      else resolve(stdout);
    });
    // A broken pipe can arrive before SSH reports the transport error.
    // Use SSH's exit status. Staging also verifies the entire remote hash.
    ssh.stdin.on('error', error => { if (error.code !== 'EPIPE') reject(error); });
    ssh.stdin.end(input);
  });
  if (input || script === inspect) return retryTransfer(transfer, sleep);
  return transfer();
}

box?.logIn();
try {
  await rollOut(hosts, { run, healthy, batch, restart: values.restart, canary: values.canary,
    build: values.deploy ? arch => relayProgram(root, arch) : null });
  if (!values.deploy) console.log(hosts.length, 'checked, no changes.', new Set(hosts.map(h => h.sha)).size, 'distinct running binaries');
} finally {
  box?.close();
}
