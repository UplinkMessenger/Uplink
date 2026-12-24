"""Run the production widgets in a disposable, local Flutter web target."""
import base64
import fcntl
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import threading
from urllib.parse import unquote, urlparse
import time

ROOT = Path(__file__).resolve().parents[2]
APP = ROOT / 'apps/uplink'
os.chdir(APP)
motion = '--build-motion' in sys.argv
out = ROOT / ('build/motion-studio' if motion else 'build/studio')
out.mkdir(parents=True, exist_ok=True)
lock = (out / 'lock').open('w')
try:
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
except BlockingIOError:
    if motion:
        sys.exit('A Motion preview build is already in progress.')
    sys.exit('Uplink Studio is running at http://127.0.0.1:7358/')

if not Path('.dart_tool/package_config.json').exists():
    subprocess.run(['flutter', 'pub', 'get'], check=True)
project = out / 'project'
project.mkdir(exist_ok=True)
for name in ['lib','assets','packages','shaders','test']:
    source = (ROOT if name == 'packages' else APP) / name
    link = project / name
    if link.is_symlink() and link.resolve() != source:
        link.unlink()
    if not link.exists():
        link.symlink_to(source, target_is_directory=True)
pub = Path('pubspec.yaml').read_text()
(project / 'pubspec.yaml').write_text(pub.replace('  assets:\n','  assets:\n    - studio_assets/images.json\n',1))
shutil.copyfile('pubspec.lock', project / 'pubspec.lock')
config = project / '.dart_tool'
config.mkdir(exist_ok=True)
for name in ['package_config.json','package_graph.json','version']:
    src = APP / '.dart_tool' / name
    if name == 'package_config.json':
        packages = json.loads(src.read_text())
        for package in packages['packages']:
            uri = package['rootUri']
            if uri.startswith('../') and uri != '../':
                package['rootUri'] = (src.parent / uri).resolve().as_uri()
        (config / name).write_text(json.dumps(packages))
    elif src.is_file():
        shutil.copyfile(src, config / name)
web = project / 'web'
web.mkdir(exist_ok=True)
(web/'index.html').write_text('''<!doctype html><html><head><base href="/"><meta charset="utf-8">
<title>Uplink Studio · Flutter</title><style>body{margin:0;background:#101010;color:#aaa;font:14px system-ui}</style></head>
<body><script src="flutter_bootstrap.js" async></script></body></html>''')

def encode(path):
    return base64.b64encode(path.read_bytes()).decode('ascii')

assets = project / 'studio_assets'
assets.mkdir(exist_ok=True)
images = {p.stem:encode(p) for p in (ROOT / 'tool/design-studio/faces').glob('*.jpg')}
images['cover'] = encode(ROOT / 'apps/website/public/art/space/hero.webp')
(assets / 'images.json').write_text(json.dumps(images))

if motion:
    # Keep the review build and its asset manifest separate from both the
    # hot-reload session and the distributable web app.
    subprocess.run(['flutter', 'build', 'web', '--no-pub', '--release',
                    '--no-web-resources-cdn', '--no-wasm-dry-run', '--no-tree-shake-icons',
                    '--dart-define=STUDIO_MOTION=true', '-t', 'test/studio/main.dart',
                    '-o', str(out / 'web')], cwd=project, check=True)
    print('Serve with python3 -m http.server 7361 --bind 127.0.0.1 --directory build/motion-studio/web')
    sys.exit(0)

# Follow the resolved editor, including local pubspec overrides.
def package_root(name):
    package_config = APP / '.dart_tool/package_config.json'
    entries = json.loads(package_config.read_text())['packages']
    uri = urlparse(next(p['rootUri'] for p in entries if p['name'] == name))
    return (package_config.parent / unquote(uri.path)).resolve()

notes_lib = package_root('uplink_notes') / 'lib'

def snapshot():
    stamps = {}
    for folder,pattern in [('lib','**/*.dart'),('packages/glacier/lib','**/*.dart'),
                           ('packages/uplink_icons/lib','**/*.dart'),
                           (notes_lib,'**/*.dart'),('assets/css','*.css'),
                           ('test/studio','*.dart'),('test','*shots.dart'),('test','themes_test.dart'),
                           (out,'restart')]:
        base = ROOT if str(folder).startswith('packages/') else APP
        for path in (base / folder).glob(pattern):
            try:
                stamps[path] = path.stat().st_mtime_ns
            except FileNotFoundError:
                continue
    return stamps

initial = snapshot()
run = subprocess.Popen(['flutter','run','--machine','--no-pub','-d','chrome',
    '--web-hostname=127.0.0.1','--web-port=7358','--no-web-resources-cdn',
    '--dart-define=STUDIO_SCENE=' + os.environ.get('UPLINK_SCENE', ''),
    '--dart-define=STUDIO_COLORS=' + os.environ.get('UPLINK_COLORS', ''),
    '-t','test/studio/main.dart'],cwd=project,stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True,bufsize=1)
started = threading.Event()
busy = threading.Event()
app_id = None

def watch():
    old = initial
    started.wait()
    dirty = set()
    sequence = 0
    while run.poll() is None:
        time.sleep(0.5)
        new = snapshot()
        changed = {p for p in old.keys() | new.keys() if old.get(p)!=new.get(p)}
        old = new
        if changed:
            dirty.update(changed)
            continue
        if not dirty or busy.is_set():
            continue
        full = any(p.name in ('fixtures.dart', 'restart') for p in dirty)
        print('Restart' if full else 'Hot reload',*dirty,flush=True)
        dirty.clear()
        sequence += 1
        msg = {'id':sequence,'method':'app.restart','params':{'appId':app_id,
               'fullRestart':full,'pause':False,'reason':'Uplink Studio edit'}}
        busy.set()
        try:
            run.stdin.write(json.dumps([msg])+'\n')
            run.stdin.flush()
        except BrokenPipeError:
            break

threading.Thread(target=watch,daemon=True).start()
print('Uplink Studio · http://127.0.0.1:7358/ · Ctrl-C to stop',flush=True)
try:
    for line in run.stdout:
        if 'Studio ready' in line:
            started.set()
        try:
            event=json.loads(line)[0]
            data=event.get('params',{})
        except (ValueError,KeyError,IndexError,AttributeError):
            print(line.rstrip()[:500],flush=True)
            continue
        kind=event.get('event')
        if kind=='app.start':
            app_id=data['appId']
        elif kind in ('app.log','daemon.logMessage','daemon.showMessage'):
            message=data.get('log',data.get('message',''))
            print(message[:600],flush=True)
            # Flutter can't reload changes to a const class's fields. Only
            # restart for that explicit rejection, never for syntax errors.
            if 'Hot reload rejected due to unsupported changes' in message:
                (out / 'restart').touch()
        elif 'id' in event:
            busy.clear()
            print(event.get('result',event.get('error')),flush=True)
except KeyboardInterrupt:
    run.terminate()
finally:
    if run.poll() is None:
        run.stdin.close()
    sys.exit(run.wait())
