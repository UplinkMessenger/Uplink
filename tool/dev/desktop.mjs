// One private profile and one relay per run. Keep both data directories for inspection.
import { spawn } from 'node:child_process';
import { createHash } from 'node:crypto';
import { once } from 'node:events';
import { existsSync, mkdirSync, mkdtempSync, writeFileSync } from 'node:fs';
import { createInterface } from 'node:readline';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../../', import.meta.url));
const app = join(root, 'apps/uplink');
const packages = join(app, '.dart_tool/package_config.json');
if (process.platform !== 'linux') throw new Error('make dev currently targets Linux.');
if (!existsSync(packages)) throw new Error('Run make bootstrap in this worktree first.');

const checkout = createHash('sha256').update(root).digest('hex').slice(0, 10);
const dir = mkdtempSync(join(tmpdir(), `uplink-${checkout}-`));
const profile = join(dir, 'profile');
const config = join(dir, 'relay.env');
mkdirSync(profile, { mode: 0o700 });
writeFileSync(config, '');
console.log(`Profile ${profile}`);

const { PATH, HOME, LANG } = process.env;
const relay = spawn('dart', [
  `--packages=${packages}`, join(root, 'services/relay/bin/relay.dart'),
  '--host', '127.0.0.1', '--port', '0', '--data', join(dir, 'data'), '--config', config,
], { cwd: dir, env: { PATH, HOME, LANG }, stdio: ['ignore', 'pipe', 'inherit'] });
let flutter;
const stop = () => {
  flutter?.kill();
  relay.kill();
};
for (const signal of ['SIGINT', 'SIGTERM', 'SIGHUP']) process.on(signal, stop);

try {
  const hub = await new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('Relay startup timed out')), 60000);
    relay.once('error', error => { clearTimeout(timer); reject(error); });
    relay.once('exit', () => {
      clearTimeout(timer);
      reject(new Error('Relay stopped during startup'));
      flutter?.kill();
    });
    const output = createInterface({ input: relay.stdout });
    output.on('line', line => {
      const match = /^Uplink relay listening on (ws:\/\/127\.0\.0\.1:\d+) /.exec(line);
      if (match) {
        clearTimeout(timer);
        resolve(match[1] + '/hub');
      }
    });
  });
  const low = process.env.LOW_MEMORY === '1';
  flutter = spawn('flutter', [
    'run', '--no-pub', '-d', 'linux', `--dart-define=GHOST_HUB=${hub}`,
    ...(low ? ['--dart-define=UPLINK_LOW_MEMORY=true'] : []),
  ], {
    cwd: app, stdio: 'inherit',
    env: {
      ...process.env, GHOST_DESK_DIR: profile, GHOST_DESK_BONJOUR: 'off',
      GHOST_DESK_UPDATES: 'off', GHOST_DESK_PEERS: '',
      ...(low ? { MALLOC_ARENA_MAX: '2', MALLOC_TRIM_THRESHOLD_: '131072' } : {}),
    },
  });
  console.log(`Hub ${hub} (relay PID ${relay.pid}, Flutter PID ${flutter.pid})`);
  const [code] = await once(flutter, 'exit');
  process.exitCode = code ?? 1;
} finally {
  stop();
}
