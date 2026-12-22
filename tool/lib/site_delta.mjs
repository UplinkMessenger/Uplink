import { createHash } from 'node:crypto';
import { readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';

// The input trees contain only ordinary files and directories. Include dotfiles and
// reject symlinks so the verifier and rsync see exactly the same set of bytes.
export function siteManifest(trees) {
  const files = Object.create(null);
  function walk(dir, prefix) {
    for (const entry of readdirSync(dir, { withFileTypes: true })) {
      const name = prefix + '/' + entry.name;
      const path = join(dir, entry.name);
      if (entry.isDirectory()) walk(path, name);
      else if (entry.isFile()) files[name] = createHash('sha256').update(readFileSync(path)).digest('hex');
      else throw new Error('Not a regular file or directory: ' + path);
    }
  }
  for (const { name, dir } of trees) walk(dir, name);
  return JSON.stringify(files);
}

// --copy-dest makes a new copy on the server. No hard links to live files, and
// removed files never arrive. A failed transfer cannot change a served directory.
export function stageSite(box, stage, trees, full) {
  const manifest = siteManifest(trees);
  box.ssh('mkdir -m 700 ' + stage);
  for (const { name, dir, live } of trees) {
    const flags = ['-rc', '--stats'];
    if (!full) flags.push('--copy-dest=' + live);
    box.rsync(flags, dir + '/', stage + '/' + name + '/');
  }
  return manifest;
}

// Read the manifest over stdin. Filenames never become shell commands.
export const verifySite = `python3 -c '
import hashlib, json, pathlib, sys
root = pathlib.Path(sys.argv[1])
expected = json.load(sys.stdin)
for path in root.rglob("*"):
    if path.is_symlink():
        sys.exit("Unexpected link: " + str(path))
    if path.is_dir():
        continue
    name = path.relative_to(root).as_posix()
    if not path.is_file() or expected.pop(name, None) != hashlib.sha256(path.read_bytes()).hexdigest():
        sys.exit("Unexpected or corrupt file: " + name)
if expected:
    sys.exit("Missing file: " + next(iter(expected)))
print("ok verified site manifest")
' "$STAGE"`;

// keep_times <staged folder> <live folder>: gives every staged file that is the live one byte for byte the time that
// one has. rsync gives each file the time of its upload, and the server's tag for a file is its time and its size, so
// without this each deploy had every browser download the unchanged engine, fonts and styles again. By their bytes,
// never by size alone, or a browser would keep a file that changed; a file whose time can't be kept is only sent again.
// Run it while the swap lock is held, so that the live folder is the one the staged one takes the place of.
export const keepTimes = `keep_times() {
  python3 -c '
import filecmp, os, pathlib, sys
staged, live = map(pathlib.Path, sys.argv[1:])
kept = 0
for path in staged.rglob("*"):
    twin = live / path.relative_to(staged)
    try:
        if path.is_symlink() or twin.is_symlink() or not path.is_file() or not twin.is_file():
            continue
        if filecmp.cmp(path, twin, shallow=False):
            served = twin.stat()
            os.utime(path, ns=(served.st_atime_ns, served.st_mtime_ns))
            kept += 1
    except OSError:
        continue
print("ok", kept, "unchanged files keep their time")
' "$1" "$2"
}`;
