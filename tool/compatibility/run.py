#!/usr/bin/env python3
"""Run a released pair first, then substitute each device with this checkout."""
import argparse
import contextlib
import json
import os
from pathlib import Path
import shlex
import shutil
import signal
import subprocess
import tempfile
import time

TOOLS = Path(__file__).resolve().parent
ROOT = TOOLS.parents[1]
TAG = 'v0.16.6'
RELEASE = 'b8ed1e53659e009e377bf40643738fb05b76699b'
SCENES = {'friends': 'ab', 'account': 'ab', 'rooms': 'abc', 'calls': 'abc', 'extras': 'ab'}


def git(repo, *args):
    return subprocess.check_output(['git', *args], cwd=repo, text=True).strip()


def prepare(work, ready):
    if ready:
        old, current = ready.resolve(), ROOT
    else:
        old, current = work / 'release', work / 'current'
        for checkout, ref in ((old, ['--branch', TAG]), (current, [])):
            subprocess.run(['git', 'clone', '-q', '--no-hardlinks', '--no-recurse-submodules',
                            *ref, str(ROOT), str(checkout)], check=True)
            subprocess.run(['make', 'bootstrap'], cwd=checkout, check=True)
    if old == current or git(old, 'rev-parse', 'HEAD') != RELEASE:
        raise RuntimeError('Expected a separate checkout of the released tag')
    for tree in (old, current):
        git(tree, 'diff', '--exit-code', 'HEAD', '--', 'lib', 'pubspec.lock')
        pins = git(tree, 'submodule', 'status', '--', 'native', 'packages', 'services')
        if any(row.startswith(('-', '+', 'U')) for row in pins.splitlines()):
            raise RuntimeError(f'Check pinned dependencies in {tree}')
        if not (tree / '.dart_tool/package_config.json').is_file():
            raise RuntimeError(f'Run make bootstrap in {tree}')
    print('Release', RELEASE, 'current', git(current, 'rev-parse', 'HEAD'), flush=True)
    return old, current


@contextlib.contextmanager
def install(tree, scenes, old):
    # Never replace a directory or any file belonging to the checkout.
    folder = tree / 'test/compatibility'
    folder.mkdir()
    sources = {f.name: f for f in TOOLS.glob('*.dart') if not f.name.endswith('relay.dart')}
    if old:
        sources.update({f.stem: f for f in TOOLS.glob('*.dart.in')})
    created = []
    try:
        for name, src in sources.items():
            target = folder / name
            target.write_bytes(src.read_bytes())
            created.append(target)
        for name in scenes:
            target = folder / f'{name}_test.dart'
            target.write_text(f"import '{name}.dart';\nimport 'peer.dart';\nvoid main() => runPeer({name});\n")
            created.append(target)
        yield
    finally:
        for target in created:
            target.unlink(missing_ok=True)
        folder.rmdir()


def compiler(work):
    # Native hooks inherit PATH and HOME, but filter out CARGO_HOME and
    # RUSTUP_HOME. Keep the existing toolchain available to the build only.
    cargo = shutil.which('cargo')
    if not cargo:
        raise RuntimeError('Cargo is required for both versions')
    binary = work / 'tools' / 'cargo'
    binary.parent.mkdir()
    args = ['env', 'CARGO_HOME=' + os.environ.get('CARGO_HOME', str(Path.home() / '.cargo')),
            'RUSTUP_HOME=' + os.environ.get('RUSTUP_HOME', str(Path.home() / '.rustup')), cargo]
    binary.write_text('#!/bin/sh\nexec ' + shlex.join(args) + ' "$@"\n')
    binary.chmod(0o700)


def start(cmd, tree, log, **environment):
    env = dict(os.environ, UPLINK_LIVE='0', FLUTTER_SUPPRESS_ANALYTICS='true',
               DART_SUPPRESS_ANALYTICS='true', **environment)
    # Fresh application directories for the platform adapters. Flutter itself
    # still needs the compiler and pub cache used by make bootstrap.
    if 'UPLINK_ROLE' in environment:
        home = log.parent / ('device-' + env['UPLINK_ROLE'])
        home.mkdir(exist_ok=True)
        env.setdefault('PUB_CACHE', str(Path.home() / '.pub-cache'))
        env['PATH'] = str(log.parent.parent / 'tools') + os.pathsep + env['PATH']
        env.update(HOME=str(home), XDG_CONFIG_HOME=str(home / 'config'), XDG_DATA_HOME=str(home / 'data'))
    with log.open('wb') as output:
        return subprocess.Popen(cmd, cwd=tree, stdin=subprocess.PIPE, stdout=output,
                                stderr=subprocess.STDOUT, env=env, start_new_session=True)


def stop(child):
    if child.poll() is not None:
        return
    for sig in (signal.SIGTERM, signal.SIGKILL):
        with contextlib.suppress(ProcessLookupError):
            os.killpg(child.pid, sig)
        try:
            child.wait(timeout=10)
            break
        except subprocess.TimeoutExpired:
            pass


def run_round(folder, old, current, name, substitute, update):
    roles = SCENES[name]
    # Repeat the account exchange both with and without upgrading the
    # release process so removal is checked across versions too.
    restart = ('a' if substitute == 'b' else 'b') if name == 'account' else ''
    folder.mkdir()
    print(f'{name} / current={substitute or "none"} upgrade={update}', flush=True)
    relay = start(['dart', '--packages=.dart_tool/package_config.json', str(TOOLS / 'relay.dart'),
                   str(folder), name], current, folder / 'relay.log')
    workers = {}
    rows = {role: {} for role in roles}
    # The first native build can take longer than a whole exchange.
    started = time.monotonic()
    end = started + 3600

    def launch(role, again=False):
        updated = role == substitute or (again and update and role == restart)
        tree = current if updated else old
        log = folder / f'{role}-{int(again)}.log'
        child = start(['flutter', '--no-version-check', 'test', '--no-pub', '-j', '1', '--reporter', 'expanded',
                       f'test/compatibility/{name}_test.dart'], tree, log,
                      UPLINK_ROUND=str(folder), UPLINK_ROLE=role, UPLINK_ROLES=roles,
                      UPLINK_AGAIN=str(int(again)), UPLINK_RESTART=restart)
        workers[role] = (child, again, log)
        print(f'  {role} {"current" if updated else TAG} pid={child.pid} restart={again}', flush=True)

    try:
        while not (folder / 'port').exists():
            if relay.poll() is not None or time.monotonic() > started + 120:
                raise RuntimeError(f'Relay did not start. See {folder / "relay.log"}')
            time.sleep(.1)
        # Compile one device at a time. Start the cold current checkout
        # first. The test devices meet at the same barrier in Dart.
        for role in sorted(roles, key=lambda r: r != substitute):
            launch(role)
            child, _, log = workers[role]
            while not (folder / f'ready-{role}').exists():
                if child.poll() is not None or relay.poll() is not None or time.monotonic() > end:
                    raise RuntimeError(f'Worker {role} did not start. See {log}')
                time.sleep(.1)
        end = time.monotonic() + 900
        while workers:
            if relay.poll() is not None or time.monotonic() > end:
                raise RuntimeError(f'Relay ended or timeout in {folder}')
            for role, (child, again, log) in list(workers.items()):
                if child.poll() is None:
                    continue
                result = folder / f'result-{role}-{int(again)}.json'
                if child.returncode or not result.exists():
                    raise RuntimeError(f'Worker {role} failed. See {log}')
                del workers[role]
                observation = json.loads(result.read_text())
                for key, value in observation['observed'].items():
                    if key in rows[role]:
                        raise RuntimeError(f'Duplicate result {role}/{key}')
                    rows[role][key] = value
                if observation['restart']:
                    if again:
                        raise RuntimeError(f'Second restart requested by {role}')
                    launch(role, True)
                elif not rows[role]:
                    raise RuntimeError(f'No observations from {role}')
            time.sleep(.2)
        (folder / 'results.json').write_text(json.dumps(rows, indent=2, ensure_ascii=False))
        return rows
    finally:
        for child, _, _ in workers.values():
            stop(child)
        if relay.poll() is None:
            try:
                relay.communicate(b'stop\n', timeout=15)
            except subprocess.TimeoutExpired:
                stop(relay)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--prepared-release', type=Path, help='Use this bootstrapped tag clone and the current tree')
    parser.add_argument('--only', nargs='+', choices=SCENES, help='Replay selected scenarios in order')
    args = parser.parse_args()
    os.umask(0o077)
    work = Path(tempfile.mkdtemp(prefix='uplink-compat-')).resolve()
    print(f'Synthetic results in {work}', flush=True)
    # Keep the reports and logs private. A default run also builds two
    # disposable checkouts, which would otherwise leave gigabytes behind.
    with tempfile.TemporaryDirectory(dir=work, prefix='build-') as build:
        old, current = prepare(Path(build), args.prepared_release)
        compare(work, old, current, args.only)


def compare(work, old, current, only):
    compiler(work)
    scenes = [n for n in SCENES if not only or n in only]
    failed = []
    with install(old, scenes, True), install(current, scenes, False):
        for name in scenes:
            reference = None
            rounds = [(role, False) for role in ['', *SCENES[name]]]
            if name == 'account':
                rounds.extend((role, True) for role in SCENES[name])
            for role, update in rounds:
                suffix = '-upgrade' if update else ''
                folder = work / f'{name}-{role or "release"}{suffix}'
                try:
                    got = run_round(folder, old, current, name, role, update)
                    if not role:
                        reference = got
                    elif reference is None:
                        raise RuntimeError('No successful release control')
                    elif got != reference:
                        changed = [f'{r}/{k}' for r in reference for k in reference[r].keys() | got[r].keys()
                                   if k not in reference[r] or k not in got[r] or reference[r][k] != got[r][k]]
                        raise RuntimeError(f'Changed observations {changed}. See {folder}')
                    print(f'  passed {sum(map(len, got.values()))} observations', flush=True)
                except RuntimeError as error:
                    print(f'  {error}', flush=True)
                    failed.append(folder.name)
    if failed:
        raise SystemExit(f'Failed rounds {failed}')


def terminate(*_):
    raise KeyboardInterrupt


if __name__ == '__main__':
    signal.signal(signal.SIGTERM, terminate)
    main()
