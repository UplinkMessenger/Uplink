import {execFileSync} from 'node:child_process';

export const UPLINK = 'UplinkMessenger/Uplink';

// A release consumes a reviewed commit. It never mirrors a working tree onto main.
export function verifyReleaseSource(root, run = execFileSync) {
  const read = (command, ...args) => run(command, args, {cwd: root, encoding: 'utf8'}).trim();
  const source = read('git', 'rev-parse', 'HEAD');
  if (!/^[0-9a-f]{40}$/.test(source) || read('git', 'status', '--porcelain', '--ignore-submodules=none')) {
    throw new Error('Release from a clean checkout of ' + UPLINK + '.');
  }
  const main = read('gh', 'api', 'repos/' + UPLINK + '/commits/main', '--jq', '.sha');
  if (main !== source) {
    throw new Error('Release source differs from ' + UPLINK + ' main. Merge the PR and build its merged commit.');
  }
  return source;
}
