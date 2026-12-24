// Moves running relays to a new build: put it on every host, restart one as a canary, then a few at a time, and roll
// back any that stops answering. tool/release/deploy-relays.mjs is the command, and supplies the hosts and SSH.
import { createHash, randomUUID } from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { gzipSync } from 'node:zlib';

const digest = bytes => createHash('sha256').update(bytes).digest('hex');

export function relayProgram(root, arch) {
  if (!['x64', 'arm64'].includes(arch)) throw new Error('Unsupported relay architecture');
  const cwd = join(root, 'services/relay');
  const git = (...args) => execFileSync('git', args, { cwd, encoding: 'utf8' }).trim();
  if (git('status', '--porcelain', '--', '.')) throw new Error('Commit the relay inputs before a fleet build');
  const source = git('rev-parse', 'HEAD:./');
  const dart = process.env.DART || 'dart';
  const compiler = execFileSync(dart, ['--version'], { encoding: 'utf8' }).trim();
  const id = digest(JSON.stringify({ source, compiler, arch, os: 'linux', entry: 'bin/relay.dart' }));
  const dir = join(root, 'build', 'relay', id);
  mkdirSync(dir, { recursive: true });
  const file = join(dir, 'ghost-relay');
  const record = join(dir, 'manifest.json');
  if (!existsSync(record) || !existsSync(file) || JSON.parse(readFileSync(record)).sha !== digest(readFileSync(file))) {
    execFileSync(dart, ['compile', 'exe', '--target-os', 'linux', '--target-arch', arch, 'bin/relay.dart', '-o', file], { cwd, stdio: 'inherit' });
    writeFileSync(record, JSON.stringify({ source, compiler, arch, sha: digest(readFileSync(file)) }, null, 2));
  }
  const bytes = readFileSync(file);
  const sha = digest(bytes);
  if (JSON.parse(readFileSync(record)).sha !== sha) throw new Error('Relay changed during preparation');
  console.log('Linux', arch, sha, record);
  return { sha, payload: gzipSync(bytes, { level: 1 }) };
}

export async function bounded(items, width, fn) {
  const results = [];
  for (let i = 0; i < items.length; i += width) {
    const batch = await Promise.allSettled(items.slice(i, i + width).map(fn));
    const errors = batch.filter(r => r.status === 'rejected').map(r => r.reason);
    if (errors.length) throw new AggregateError(errors, errors.map(e => e.message).join(', '));
    results.push(...batch.map(r => r.value));
  }
  return results;
}

// Only already provisioned hosts. Neither the environment nor the unit is replaced.
// Refuse changes made outside this rollout between inspection and activation.
export const preamble = `set -eu
SUDO=; [ "$(id -u)" -eq 0 ] || SUDO=sudo
bin=/opt/ghost-relay/ghost-relay
unit=/etc/systemd/system/ghost-relay.service
config=/etc/ghost-relay/env
hash() { $SUDO sha256sum "$1" | cut -d' ' -f1; }
alive() {
  $SUDO systemctl is-active --quiet ghost-relay &&
    [ "$(curl -fsS --max-time 4 http://127.0.0.1:18787/)" = "Ghost Messaging relay" ]
}
ready() {
  body=$(curl -fsS --max-time 4 http://127.0.0.1:18787/readyz) || return 1
  # Older binaries return the root banner on every unrecognized route.
  if [ "$1" = compatible ] && [ "$body" = "Ghost Messaging relay" ]; then return 0; fi
  printf '%s' "$body" | grep -q '"ready":true' || return 1
  if [ "$1" = required ]; then
    printf '%s' "$body" | grep -q '"syncSlots":6' || return 1
    printf '%s' "$body" | grep -q '"peerJournal":true' || return 1
    printf '%s' "$body" | grep -q '"forwardDurable":true' || return 1
  fi
}
current() {
  pid=$($SUDO systemctl show --value -p MainPID ghost-relay)
  test "$pid" -gt 0
  test "$(hash "/proc/$pid/exe")" = "$(hash "$bin")"
  test "$($SUDO systemctl show --value -p NeedDaemonReload ghost-relay)" = no
  started=$(date -d "$($SUDO systemctl show --value -p ExecMainStartTimestamp ghost-relay)" +%s)
  for file in "$unit" "$config"; do
    if $SUDO test -e "$file"; then test "$($SUDO stat -c %Y "$file")" -le "$started"; fi
  done
}
`;

export const inspect = preamble + `alive
ready compatible
current
uname -m
hash "$bin"
# Verify staged programs before opening the upload's stdin.
for candidate in "$bin".stage-*; do
  if [ -f "$candidate" ] && [ -x "$candidate" ] && [ ! -L "$candidate" ]; then
    digest=$(hash "$candidate")
    if [ "$candidate" = "$bin.stage-$digest" ]; then echo "$digest"; fi
  fi
done
`;

export function commands(host, artifact) {
  const { sha } = artifact;
  if (![sha, host.sha].every(s => /^[0-9a-f]{64}$/.test(s))) throw new Error('Invalid relay digest');
  const rollout = randomUUID();
  const lock = preamble + `exec 9>"$HOME/.uplink-relay.lock"
flock -w 60 9
stage="$bin.stage-${sha}"
marker="$bin.rollout"
previous="$bin.previous"
`;
  const guard = lock + `alive
current
test "$(hash "$bin")" = ${host.sha}
`;
  const restart = (checkReady = true) => `$SUDO systemctl restart ghost-relay
for n in $(seq 1 20); do
  if alive && ready ${checkReady ? 'required' : 'compatible'}; then exit 0; fi
  sleep 1
done
exit 1`;
  return {
    stage: guard + `tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
gzip -dc > "$tmp/program"
test "$(hash "$tmp/program")" = ${sha}
chmod 755 "$tmp/program"
(cd "$tmp" && timeout 10 ./program --help > /dev/null)
$SUDO install -m 755 "$tmp/program" "$stage"
test "$(hash "$stage")" = ${sha}`,
    activate: guard + `test "$(hash "$stage")" = ${sha}
ready compatible
case "$body" in
  "Ghost Messaging relay") format=legacy ;;
  *'"syncSlots":6'*'"peerJournal":true'*) format=current ;;
  *) format=journal ;;
esac
echo "$format" | $SUDO tee "$previous.format" >/dev/null
$SUDO cp -p "$bin" "$previous.next"
$SUDO mv "$previous.next" "$previous"
echo ${rollout} | $SUDO tee "$marker" >/dev/null
$SUDO mv "$stage" "$bin"
${restart()}`,
    rollback: lock + `test "$($SUDO cat "$marker")" = ${rollout}
test "$(hash "$bin")" = ${sha}
test "$(hash "$previous")" = ${host.sha}
format=$($SUDO cat "$previous.format")
if [ "$format" != current ]; then
  # Stop the writer before deciding whether the previous binary can read
  # all committed data. A legacy reader could silently fork newer edits.
  $SUDO systemctl stop ghost-relay
  if $SUDO test -s /var/lib/ghost-relay/forward.log || $SUDO test -s /var/lib/ghost-relay/sync.log || $SUDO grep -Eq '^GHOST_FED_GRANTS=.+' "$config" 2>/dev/null; then
    echo "Unsafe downgrade. Keeping ${sha} because journal or replica data needs a compatible reader." >&2
    $SUDO systemctl start ghost-relay
    exit 1
  fi
else
  test "$format" = current
fi
$SUDO cp -p "$previous" "$stage"
$SUDO mv "$stage" "$bin"
${restart(false)}`,
  };
}

// SSH 255 means transport failure. Only repeat inspection or an upload
// guarded by the previous digest. Activation and rollback are never replayed.
export async function retryTransfer(operation, pause) {
  for (let attempt = 0; ; attempt++) {
    try {
      return await operation();
    } catch (e) {
      if (e.code !== 255 || attempt >= 2) throw e;
      await pause(1500 * (attempt + 1));
    }
  }
}

export async function rollOut(hosts, { run, build, healthy, batch, restart, canary }) {
  const programs = new Map();
  await bounded(hosts, 4, async host => {
    const [cpu, sha, ...staged] = (await run(host, inspect)).trim().split(/\s+/);
    const arch = { x86_64: 'x64', aarch64: 'arm64' }[cpu];
    if (!arch || !/^[a-f0-9]{64}$/.test(sha)) throw new Error(host.code + ' cannot be identified');
    Object.assign(host, { arch, sha, staged });
  });
  await healthy(hosts);
  if (!build) return;
  const changes = [];
  for (const host of hosts) {
    if (!programs.has(host.arch)) programs.set(host.arch, build(host.arch));
    const artifact = programs.get(host.arch);
    if (artifact.sha === host.sha && !restart) {
      console.log(host.code, 'unchanged');
      continue;
    }
    changes.push({ host, artifact, steps: commands(host, artifact) });
  }
  await bounded(changes, 4, async ({ host, steps, artifact }) => {
    if (host.staged.includes(artifact.sha)) {
      console.log(host.code, 'verified existing stage');
    } else {
      await run(host, steps.stage, artifact.payload);
      console.log(host.code, 'staged');
    }
  });
  const first = changes.find(c => c.host.code === canary) || changes[0];
  if (!first) return;
  const activate = async ({ host, steps, artifact }) => {
    console.log(host.code, 'activating');
    try {
      await run(host, steps.activate);
      await healthy([host], true);
      const [, sha] = (await run(host, inspect)).trim().split(/\s+/);
      if (sha !== artifact.sha) throw new Error('running binary differs');
    } catch (err) {
      console.error(host.code, 'activation failed, checking rollback');
      try {
        await run(host, steps.rollback);
        await healthy([host], true);
      } catch (recovery) {
        throw new Error(host.code + ' activation failed (' + err.message + '), recovery unverified for ' + artifact.sha + ': ' + recovery.message);
      }
      throw new Error(host.code + ' rolled back: ' + err.message);
    }
  };
  await activate(first);
  try {
    await healthy(hosts, true);
  } catch (err) {
    try {
      await run(first.host, first.steps.rollback);
      await healthy(hosts, true);
    } catch (recovery) {
      throw new Error(first.host.code + ' mesh regression, recovery unverified for ' + first.artifact.sha + ': ' + recovery.message);
    }
    throw new Error(first.host.code + ' rolled back after mesh regression: ' + err.message);
  }
  const rest = changes.filter(c => c !== first);
  for (let i = 0; i < rest.length; i += batch) {
    const active = [];
    try {
      await bounded(rest.slice(i, i + batch), batch, async change => {
        await activate(change);
        active.push(change);
      });
      await healthy(hosts, true);
    } catch (failure) {
      // bounded waits for every member. activate already attempted to
      // restore failed members. Reverse only the siblings that succeeded.
      const failures = [failure];
      for (const { host, steps } of active.reverse()) {
        try {
          await run(host, steps.rollback);
          await healthy([host], true);
        } catch (err) {
          failures.push(new Error(host.code + ' recovery failed: ' + err.message));
        }
      }
      try {
        await healthy(hosts, true);
      } catch (err) {
        failures.push(err);
      }
      throw new AggregateError(failures, failures.map(err => err.message).join(', '));
    }
  }
}
