import { execFileSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { mkdirSync, readFileSync } from 'node:fs';
import { basename, join } from 'node:path';

// Run the checked-in scanner in a new private directory, including on resume.
// Never accept the public badge, an old release record, or an arbitrary report path.
export function checkReleaseSecurity(root, source) {
  const git = (...args) => execFileSync('git', args, { cwd: root, encoding: 'utf8', maxBuffer: 128 << 20 }).trimEnd();
  const stable = () => {
    if (!/^[0-9a-f]{40}$/.test(source) || git('rev-parse', 'HEAD') !== source ||
        git('status', '--porcelain', '--ignore-submodules=none')) {
      throw new Error('Security check requires an unchanged, clean release checkout');
    }
  };
  stable();
  const expected = new Map([['Uplink', source]]);
  const pins = new Map();
  const entries = git('ls-tree', '-r', '-z', source).split('\0');
  for (const line of entries) {
    const pin = /^160000 commit ([a-f0-9]{40})\t(.+)$/.exec(line);
    if (pin) pins.set(pin[2], pin[1]);
  }
  // The public release tree vendors its components. In that layout their files
  // are part of the exact Uplink commit and the scanner reports one result.
  const hasBlob = path => entries.some(row => row.includes(' blob ') && row.endsWith('\t' + path));
  const flat = !pins.size && !hasBlob('.gitmodules') && hasBlob('services/relay/pubspec.yaml') && hasBlob('packages/uplink_crypto/pubspec.yaml');
  const modules = flat ? '' : git('show', source + ':.gitmodules');
  for (const entry of modules.split(/^\[submodule /m).slice(1)) {
    const path = /^\s*path\s*=\s*(\S+)/m.exec(entry)?.[1];
    const repo = basename(/^\s*url\s*=\s*(\S+)/m.exec(entry)?.[1] ?? '', '.git');
    if (!repo || expected.has(repo) || !pins.has(path)) throw new Error('Security check requires exact component revisions');
    expected.set(repo, pins.get(path));
    pins.delete(path);
  }
  if (pins.size || (!flat && expected.size === 1)) throw new Error('Security check has incomplete component metadata');

  const run = randomUUID();
  const parent = join(root, 'build/security');
  const dir = join(parent, run);
  mkdirSync(parent, { recursive: true, mode: 0o700 });
  mkdirSync(dir, { mode: 0o700 });
  const counts = join(dir, 'release.json');
  let result;
  try {
    execFileSync(process.execPath, [join(root, 'tool/ci/security.mjs'), '--out', dir,
      '--counts', counts, '--release-run', run, '--revision', source], { cwd: root, stdio: 'ignore' });
    result = JSON.parse(readFileSync(counts, 'utf8'));
  } catch {
    throw new Error('Security check unavailable. See private run ' + run);
  }
  const remaining = new Map(expected);
  if (result?.run !== run || !Array.isArray(result.lines) ||
      !result.lines.every(row => row?.state === 'passed' && remaining.get(row.repo) === row.commit && remaining.delete(row.repo)) ||
      remaining.size) {
    throw new Error('Security check incomplete, stale or failed. See private run ' + run);
  }
  stable();
  return { run, at: new Date().toISOString(), revisions: Object.fromEntries(expected) };
}
