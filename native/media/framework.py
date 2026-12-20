"""Combine the two macOS slices into the dynamic framework used by Flutter."""
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile


def run(*args):
    subprocess.run(args, check=True)


work, output = map(Path, sys.argv[1:])
output.mkdir(parents=True, exist_ok=True)
dest = output / 'Mpv.xcframework'
with tempfile.TemporaryDirectory(dir=work) as tmp:
    root = Path(tmp)
    framework = root / 'Mpv.framework'
    version = framework / 'Versions/A'
    resources = version / 'Resources'
    resources.mkdir(parents=True)
    binary = version / 'Mpv'
    slices = [work / arch / 'prefix/lib/libmpv.dylib' for arch in ['arm64', 'x86_64']]
    run('lipo', '-create', *slices, '-output', binary)
    if set(subprocess.check_output(['lipo', '-archs', binary], text=True).split()) != {'arm64', 'x86_64'}:
        raise RuntimeError('Expected arm64 and x86_64 slices')
    run('install_name_tool', '-id', '@rpath/Mpv.framework/Versions/A/Mpv', binary)
    deps = subprocess.check_output(['otool', '-L', binary], text=True)
    for line in deps.splitlines():
        if line.startswith('\t') and not line.lstrip().startswith(('/usr/lib/', '/System/Library/', '@rpath/Mpv.framework/')):
            raise RuntimeError('Unexpected non-system dependency ' + line)
    (resources / 'Info.plist').write_bytes(plistlib.dumps(dict(
        CFBundleExecutable='Mpv', CFBundleName='Mpv', CFBundleIdentifier='org.mpv-player.mpv',
        CFBundlePackageType='FMWK', CFBundleVersion='1', CFBundleShortVersionString='0.42.0',
        CFBundleSupportedPlatforms=['MacOSX'], LSMinimumSystemVersion='12.0')))
    (framework / 'Versions/Current').symlink_to('A')
    (framework / 'Resources').symlink_to('Versions/Current/Resources')
    (framework / 'Mpv').symlink_to('Versions/Current/Mpv')
    xc = root / 'Mpv.xcframework'
    run('xcodebuild', '-create-xcframework', '-framework', framework, '-output', xc)
    if dest.exists():
        shutil.rmtree(dest)
    shutil.copytree(xc, dest, symlinks=True)
link = output / '.symlinks/mpv/macos'
link.parent.mkdir(parents=True, exist_ok=True)
if link.is_symlink():
    link.unlink()
link.symlink_to('../../Mpv.xcframework/macos-arm64_x86_64')
if not (link / 'Mpv.framework/Mpv').is_file():
    raise RuntimeError('Missing universal Mpv binary')
