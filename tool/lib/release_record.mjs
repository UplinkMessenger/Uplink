import { mkdirSync, readFileSync, unlinkSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

// A second invocation would also edit the GitHub draft and shared build outputs.
export function claimRelease(dir) {
  mkdirSync(dir, { recursive: true });
  const lock = join(dir, 'publisher.pid');
  const own = () => writeFileSync(lock, String(process.pid), { flag: 'wx' });
  try {
    own();
  } catch (err) {
    if (err.code !== 'EEXIST') throw err;
    const pid = Number(readFileSync(lock, 'utf8'));
    if (!Number.isSafeInteger(pid) || pid < 1) throw new Error('Invalid release lock ' + lock);
    try {
      process.kill(pid, 0);
      throw new Error('Release already running as PID ' + pid);
    } catch (check) {
      if (check.code !== 'ESRCH') throw check;
    }
    unlinkSync(lock);
    own();
  }
  process.once('exit', () => {
    try { if (readFileSync(lock, 'utf8') === String(process.pid)) unlinkSync(lock); } catch {}
  });
}

// Keep a complete record for each feed. Codes are platform-specific (especially macOS).
export const feeds = { android: 'apk.json', mac: 'mac.json', windows: 'windows.json', linux: 'linux.json', web: 'app/version.json' };

export function verifyFeed(record, name, feed) {
  if (!/^\d+\.\d+\.\d+$/.test(feed.version)) throw new Error(name + ' version missing');
  const remote = feed.version.split('.').map(Number);
  const next = record.version.split('.').map(Number);
  const diff = remote.map((n, i) => n - next[i]).find(n => n !== 0) || 0;
  if (diff > 0) throw new Error(name + ' is already on a newer version');
  const old = record.feeds[feeds[name]];
  if (diff < 0) {
    if (old) throw new Error(name + ' has reverted since this release');
    return false;
  }
  if (name === 'web') {
    if (Number(feed.build_number) !== record.build) throw new Error('Web build number differs');
    return true;
  }
  if (!Number.isSafeInteger(feed.versionCode) || feed.versionCode <= 0) throw new Error(name + ' build number missing');
  if (['windows', 'linux'].includes(name) && (String(feed.run) !== record.runs[name] || feed.versionCode !== record.build)) {
    throw new Error(name + ' feed identifies another CI run or build');
  }
  const artifacts = [feed];
  if (name === 'linux') artifacts.push(feed.tar);
  if (name === 'mac') artifacts.push(feed.dmg);
  for (const file of artifacts) {
    if (!Number.isSafeInteger(file?.bytes) || file.bytes < 1 || !/^[a-f0-9]{64}$/.test(file.sha256) || !file.url || !/^[\w.-]+$/.test(file.url)) throw new Error(name + ' feed incomplete');
  }
  if (old && (old.versionCode !== feed.versionCode || old.sha256 !== feed.sha256 ||
      old.tar?.sha256 !== feed.tar?.sha256 || old.dmg?.sha256 !== feed.dmg?.sha256)) throw new Error(name + ' changed since verification');
  return true;
}

export async function readFeed(name) {
  const response = await fetch('https://satellite.im/' + feeds[name] + '?t=' + Date.now(), {
    cache: 'no-store', signal: AbortSignal.timeout(20000),
  });
  if (!response.ok) throw new Error(feeds[name] + ' returned ' + response.status);
  return response.json();
}
