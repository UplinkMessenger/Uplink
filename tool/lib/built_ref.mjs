// A runner builds its own checkout. Compare the actual inputs, including the
// contents of the pinned submodules, even when resuming a completed run.
import { execFileSync } from 'node:child_process';
import { join } from 'node:path';

const read = (cmd, args, cwd) => execFileSync(cmd, args, { cwd, encoding: 'utf8', maxBuffer: 128 << 20 }).trimEnd();
const api = path => JSON.parse(read('gh', ['api', path]));
const input = path => /^(assets|hook|lib|linux|native|packages|services\/relay|shaders|web|windows|tool\/adapters)\/|^(pubspec\.(lock|yaml)|analysis_options\.yaml)$|^tool\/.*helper/.test(path)
  && !/\/test\/(.*\/)?failures\/.*\.png$/.test(path);

// The files of a checkout by path, those of its pinned parts among them, and in `pins` the commit of each part.
function localFiles(root, rev = 'HEAD', prefix = '', files = new Map(), pins = new Map()) {
  const entries = read('git', ['ls-tree', '-r', '-z', rev, '.'], root);
  for (const row of entries.split('\0').filter(Boolean)) {
    const [mode, type, sha] = row.slice(0, row.indexOf('\t')).split(' ');
    const path = row.slice(row.indexOf('\t') + 1);
    const key = prefix + path;
    if (type === 'commit' && input(key + '/')) {
      pins.set(key, sha);
      localFiles(join(root, path), sha, key + '/', files, pins);
    }
    if (type === 'blob' && input(key)) files.set(key, mode + ':' + sha);
  }
  return { files, pins };
}

// The tree a runner built from holds a part either as its files (glyph's copy) or as its commit (Uplink itself).
export function verifyInputs(files, tree, pins = new Map()) {
  if (tree.truncated) throw new Error('GitHub returned an incomplete desktop source tree');
  const remote = new Map(tree.tree.filter(e => e.type === 'blob' && input(e.path)).map(e => [e.path, e.mode + ':' + e.sha]));
  const parts = tree.tree.filter(e => e.type === 'commit' && input(e.path + '/'));
  const own = [...files.keys()].filter(p => !parts.some(e => p.startsWith(e.path + '/')));
  const changed = [...new Set([...own, ...remote.keys()])].filter(p => files.get(p) !== remote.get(p))
    .concat(parts.filter(e => pins.get(e.path) !== e.sha).map(e => e.path));
  if (!remote.has('pubspec.yaml') || changed.length) throw new Error('Desktop sources differ from this release: ' + changed.slice(0, 6).join(', '));
}

export function desktopSha(root, repo, ref) {
  const base = 'repos/' + repo + '/git/trees/';
  const sha = /^[a-f0-9]{40}$/.test(ref) ? ref : api('repos/' + repo + '/commits/' + encodeURIComponent(ref)).sha;
  const tree = repo === 'InfamousVague/glyph' ? api(base + sha).tree.find(e => e.path === 'messaging')?.sha : sha;
  if (!tree) throw new Error('No Uplink tree at ' + ref);
  const { files, pins } = localFiles(root);
  verifyInputs(files, api(base + tree + '?recursive=1'), pins);
  return sha;
}

export function resumed({ root, repo, workflow, run, expected }) {
  if (!/^\d+$/.test(run)) throw new Error('Invalid workflow run number');
  const r = api('repos/' + repo + '/actions/runs/' + run);
  if (r.path !== '.github/workflows/' + workflow || r.event !== 'workflow_dispatch' ||
      r.head_repository?.id !== r.repository?.id || (expected && expected !== r.head_sha)) {
    throw new Error('Run ' + run + ' does not match the selected release workflow and commit');
  }
  return { run, repo, sha: desktopSha(root, repo, r.head_sha) };
}
