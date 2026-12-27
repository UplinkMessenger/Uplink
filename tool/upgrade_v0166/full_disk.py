#!/usr/bin/env python3
"""Run from a bootstrapped app checkout on macOS. No installed app or device is used."""
import contextlib
import errno
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time

APP = Path(__file__).resolve().parents[2]
RECORD = APP / 'test/upgrade_v0166/recording'
CORE = APP / 'native/core'
MIB = 1024 * 1024
LIMIT = 256 * MIB
RUST = ('database-open', 'linked', 'published-link', 'import-committed',
        'history-created', 'history-half', 'history-written', 'history-flushed', 'history-published', 'export-committed')
DART = ('before-header', 'header-created', 'header-half', 'header-written',
        'header-flushed', 'header-published', 'finished')


def require(condition, reason):
    if not condition:
        raise RuntimeError(reason)


@contextlib.contextmanager
def image():
    require(sys.platform == 'darwin', 'This drill requires macOS')
    root = Path(tempfile.mkdtemp(prefix='uplink-upgrade-')).resolve()
    mount = root / 'volume'
    dmg = root / 'upgrade.dmg'
    mount.mkdir()
    attached = False
    try:
        require(shutil.disk_usage(root).free > 4 * 1024 * MIB, 'Not enough space for a disposable image')
        subprocess.run(['hdiutil', 'create', '-quiet', '-type', 'UDIF', '-fs', 'HFS+', '-size', '256m',
                        '-volname', 'UplinkUpgradeTest', dmg], check=True)
        reply = subprocess.check_output(['hdiutil', 'attach', '-plist', '-noautoopen', '-nobrowse', '-mountpoint', mount, dmg])
        attached = True
        entity, = [e for e in plistlib.loads(reply)['system-entities'] if e.get('mount-point') == str(mount)]
        device = os.stat(entity['dev-entry']).st_rdev
        require(mount.is_mount() and device == mount.stat().st_dev != root.stat().st_dev, 'Image mount mismatch')
        (mount / '.upgrade-test').write_text('v0.16.6')
        print('Mounted isolated volume', mount, flush=True)
        yield mount, device
    finally:
        # Never remove a directory tree containing an attached volume.
        if attached or mount.is_mount():
            for attempt in range(6):
                if subprocess.run(['hdiutil', 'detach', mount], check=attempt == 5).returncode == 0:
                    break
                time.sleep(2)
        require(not mount.is_mount(), 'Image is still mounted')
        mount.rmdir()
        dmg.unlink(missing_ok=True)
        root.rmdir()


@contextlib.contextmanager
def full(mount, device):
    # All writes use the checked directory descriptor. A disappearing mount
    # cannot redirect a write onto the host. Bound the byte count as well.
    directory = os.open(mount, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        volume = os.fstatvfs(directory)
        require(os.fstat(directory).st_dev == device != mount.parent.stat().st_dev, 'Wrong device')
        require(0 < volume.f_blocks * volume.f_frsize <= LIMIT, 'Wrong volume size')
        fd = os.open('filler', os.O_CREAT | os.O_EXCL | os.O_WRONLY | os.O_NOFOLLOW, 0o600, dir_fd=directory)
        total = 0
        try:
            try:
                for size in (MIB, 4096, 1):
                    block = b'x' * size
                    while True:
                        require(total + size <= LIMIT, 'Unexpected capacity')
                        try:
                            count = os.write(fd, block)
                        except OSError as e:
                            if e.errno != errno.ENOSPC:
                                raise
                            break
                        require(count > 0, 'No write progress')
                        total += count
                os.fsync(fd)
            finally:
                os.close(fd)
            free = os.fstatvfs(directory).f_bavail
            require(free == 0, f'{free} blocks still available')
            print('Confirmed ENOSPC and zero available blocks', flush=True)
            yield
        finally:
            os.unlink('filler', dir_fd=directory)
    finally:
        os.close(directory)


def rust_executable():
    out = subprocess.check_output(['cargo', 'test', '--locked', '--lib', '--no-run', '--message-format=json-render-diagnostics'], cwd=CORE)
    binaries = [x['executable'] for x in map(json.loads, out.splitlines()) if x.get('executable') and x['profile']['test']]
    binary, = binaries
    return [binary, '--exact', 'chats::tests::recorded_upgrade', '--ignored', '--nocapture']


def flutter(mount, point):
    return ['flutter', 'test', '--no-pub', '-j', '1', '--reporter', 'expanded', 'test/upgrade_v0166/messages_test.dart'], {
        'cwd': APP,
        'env': dict(os.environ, UPLINK_LIVE='0', UPLINK_0166_DISK=str(mount), UPLINK_0166_POINT=point)
    }


def wait_for_cut(child, request, point, log):
    deadline = time.monotonic() + 180
    while not request.exists() or request.read_text() != point:
        if child.poll() is not None:
            log.seek(0)
            output = log.read().decode(errors='replace')
            raise RuntimeError(f'Worker exited before {point}: {output[-3000:]}')
        require(time.monotonic() < deadline, f'Worker stalled before {point}')
        time.sleep(.04)


def check_copy(source, target, published=False):
    for f in source.rglob('*'):
        if not f.is_file():
            continue
        rel = f.relative_to(source)
        if published and rel.as_posix() == 'messages/maya/standalone.json':
            continue  # Its complete logical contents are checked by the Flutter reader.
        require(f.read_bytes() == (target / rel).read_bytes(), f'{rel} changed at {target.name}')


def replay():
    os.environ['UPLINK_LIVE'] = '0'
    rust = rust_executable()
    with image() as (mount, device):
        cases = mount / 'cases'
        cases.mkdir()
        points = ('full', *RUST, 'full-history', *DART, 'full-header')
        for point in points:
            print('Checking', point, flush=True)
            case = cases / point
            shutil.copytree(RECORD, case)
            folder = case / 'messages'
            (folder / 'requested').write_text(point)
            request = folder / 'reached'
            if point in ('full', 'full-history') or point in RUST:
                command = rust
                options = {'cwd': folder / 'maya', 'env': dict(os.environ, UPLINK_UPGRADE_POINT=point)}
            else:
                command, options = flutter(mount, point)
            if point == 'full':
                with full(mount, device):
                    subprocess.run(command, check=True, timeout=60, **options)
            else:
                capture = point in DART
                if capture:
                    command.insert(2, '--verbose')
                with tempfile.TemporaryFile() as log, subprocess.Popen(
                    command, stdout=log if capture else None, stderr=subprocess.STDOUT if capture else None, **options
                ) as child:
                    try:
                        wait_for_cut(child, request, point, log)
                        with full(mount, device):
                            if point in RUST:
                                child.kill()
                                require(child.wait(timeout=15) == -signal.SIGKILL, 'Wrong worker status')
                                print('Confirmed SIGKILL at', point, flush=True)
                            else:
                                request.rename(folder / 'full')
                                status = child.wait(timeout=60)
                                if capture:
                                    log.seek(0)
                                    output = log.read().decode(errors='replace')
                                    killed = re.search(r'flutter_tester process at pid (\d+) exited with code=-9\b', output)
                                    require(status != 0 and killed, f'No SIGKILL confirmed at {point}: {output[-1600:]}')
                                    print('Confirmed SIGKILL at', point, flush=True)
                                else:
                                    require(status == 0, 'Failed disk-full write check')
                    finally:
                        if child.poll() is None:
                            child.kill()
            check_copy(RECORD, case, point in ('header-published', 'finished'))
        require({case.name for case in cases.iterdir()} == set(points), 'Missing upgrade case')
        command, options = flutter(mount, 'retry')
        subprocess.run(command, check=True, timeout=360, **options)
        for case in cases.iterdir():
            require((case / 'verified').read_text() == case.name, f'Missing comparison for {case.name}')
            check_copy(RECORD, case, published=True)
        print(f'Reopened {len(points)} profiles twice and compared the recording', flush=True)


if __name__ == '__main__':
    replay()
