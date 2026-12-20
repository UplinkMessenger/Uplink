"""Build libmpv from pinned inputs into a private, per-checkout cache."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import fcntl
import hashlib
import json
import os
from pathlib import Path
import platform
import shutil
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
CACHE = HERE.parents[1] / 'build' / 'native-media'
PINS = json.loads((HERE / 'sources.json').read_text())
EXTRA = {'macos': {'libpng', 'uchardet'}, 'android': {'helper', 'mbedtls'}}
THIRD_PARTY = {'fast_float': 'fast_float', 'glad': 'glad', 'vulkan': 'Vulkan-Headers'}


def run(*args, **kwargs):
    subprocess.run(args, check=True, **kwargs)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def fetch(name):
    pin = PINS[name]
    dest = CACHE / pin['sha256']
    if not dest.exists() or digest(dest) != pin['sha256']:
        with tempfile.NamedTemporaryFile(dir=CACHE, delete=False) as download:
            temp = Path(download.name)
        try:
            run('curl', '-fsSL', '--proto', '=https', '--retry', '3', '-o', temp, pin['url'])
            if digest(temp) != pin['sha256']:
                raise ValueError('Download checksum mismatch for ' + name)
            temp.replace(dest)
        finally:
            temp.unlink(missing_ok=True)
    return dest


def extract(target, work):
    source = work / 'source'
    if (source / '.ready').exists():
        return
    with tempfile.TemporaryDirectory(dir=work) as tmp:
        root = Path(tmp) / 'source'
        for name in sorted(PINS.keys() - EXTRA['android' if target == 'macos' else 'macos'],
                           key=lambda n: n in THIRD_PARTY):
            dest = root / name
            if name in THIRD_PARTY:
                dest = root / 'libplacebo' / '3rdparty' / THIRD_PARTY[name]
            dest.mkdir(parents=True, exist_ok=True)
            run('tar', '-xf', fetch(name), '--strip-components=1', '-C', dest)
        patches = ['mpv', 'ffmpeg'] if target == 'android' else [
            'missing-objc', 'cocoa-without-swift', 'apple-framework-links', 'mac-client-without-swift']
        for name in patches:
            run('patch', '-p1', '-i', HERE / target / (name + '.patch'),
                cwd=root / (name if target == 'android' else 'mpv'))
        (root / '.ready').touch()
        root.rename(source)


def tools():
    # Apple's /usr/bin/python3 can predate the minimum for Meson.
    version = next((p for p in [shutil.which('python3.' + str(v)) for v in range(11, 16)]
                    if p), sys.executable)
    env = CACHE / ('tools-' + digest(HERE / 'tools.txt')[:16])
    if not (env / '.ready').exists():
        run(version, '-m', 'venv', env)
        run(env / 'bin/python', '-m', 'pip', 'install', '--disable-pip-version-check',
            '--only-binary=:all:', '--require-hashes', '-r', HERE / 'tools.txt')
        (env / '.ready').touch()
    os.environ['PATH'] = str(env / 'bin') + os.pathsep + os.environ['PATH']


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('target', choices=['macos', 'android'])
    parser.add_argument('--ndk', type=Path)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    script = HERE / ('build-' + args.target + '-arch.sh')
    inputs = [Path(__file__), HERE / 'sources.json', HERE / 'tools.txt', script]
    if args.target == 'android':
        if not args.ndk or not (args.ndk / 'source.properties').is_file():
            parser.error('Android needs --ndk with an installed Android NDK')
        inputs.extend(sorted((HERE / 'android').glob('*')))
        inputs.append(args.ndk / 'source.properties')
    else:
        inputs.append(HERE / 'framework.py')
        inputs.extend(sorted((HERE / 'macos').glob('*.patch')))
    key = hashlib.sha256(platform.machine().encode())
    for path in inputs:
        key.update(path.read_bytes())
    work = CACHE / (args.target + '-' + key.hexdigest()[:20])
    work.mkdir(parents=True, exist_ok=True)
    with (CACHE / 'lock').open('w') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        tools()
    with (work / 'lock').open('w') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        extract(args.target, work)

        def build(arch):
            flags = [] if args.target == 'macos' else [args.ndk.resolve(), args.output.resolve() / arch]
            run('bash', script, arch, *flags, cwd=work)

        slices = ['arm64', 'x86_64'] if args.target == 'macos' else ['arm64-v8a', 'armeabi-v7a', 'x86_64', 'x86']
        os.environ.setdefault('JOBS', str(max(1, min(6, (os.cpu_count() or 2) // 2))))
        with ThreadPoolExecutor(max_workers=2) as pool:
            list(pool.map(build, slices))
        if args.target == 'macos':
            run(sys.executable, HERE / 'framework.py', work, args.output.resolve())


if __name__ == '__main__':
    main()
