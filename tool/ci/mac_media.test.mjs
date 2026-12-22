import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, before, test } from 'node:test';
import { fileURLToPath } from 'node:url';

// What a recorded voice and a pasted picture cost on a Mac, and a recorded voice on an iPhone, whose files are the
// Mac's (the performance audit of 2026-12-21, batch "media"). The app's own Swift is compiled as it is, against
// mac_media/standins.swift in place of Flutter and WebRTC, and run by mac_media/voice.swift and mac_media/paste.swift.
const app = fileURLToPath(new URL('../../apps/uplink/', import.meta.url));
const programs = fileURLToPath(new URL('./mac_media/', import.meta.url));
const runner = file => join(app, 'macos/Runner', file);
const sdk = name => process.platform === 'darwin' && spawnSync('xcrun', ['--sdk', name, '--find', 'swiftc']).status === 0;
const skip = sdk('macosx') ? false : 'needs a Mac with Xcode';

let dir;
before(() => { dir = mkdtempSync(join(tmpdir(), 'uplink-mac-media-')); });
after(() => rmSync(dir, { recursive: true, force: true }));

function run(command, args) {
  const { status, stdout, stderr } = spawnSync(command, args, { encoding: 'utf8', maxBuffer: 1 << 26 });
  assert.equal(status, 0, command + ' ' + args.join(' ') + '\n' + stdout + stderr);
  for (const line of stdout.split('\n')) if (line.startsWith('PERF|')) console.log(line);
  return stdout;
}
const swiftc = (...args) => run('xcrun', ['swiftc', '-swift-version', '5', '-suppress-warnings', ...args]);

/** A folder with the modules the app's files import: `flutter` with everything in it, the others empty. */
function modules(folder, flutter, ...target) {
  mkdirSync(folder);
  writeFileSync(join(folder, 'empty.swift'), '');
  for (const [name, source] of [[flutter, join(programs, 'standins.swift')], ['WebRTC', join(folder, 'empty.swift')], ['flutter_webrtc', join(folder, 'empty.swift')]]) {
    swiftc(...target, '-O', '-parse-as-library', '-module-name', name, '-emit-module', '-emit-module-path', join(folder, name + '.swiftmodule'),
      '-emit-object', '-o', join(folder, name + '.o'), source);
  }
  return folder;
}
let forMac;
function program(name, ...files) {
  forMac ??= modules(join(dir, 'mac'), 'FlutterMacOS');
  swiftc('-O', '-I', forMac, join(forMac, 'FlutterMacOS.o'), join(programs, name + '.swift'), ...files, '-o', join(dir, name));
  return (...args) => run(join(dir, name), args);
}

test('a recording\'s voice opened, and the time someone missed of one', { skip }, () => {
  const voice = program('voice', runner('Scribe.swift'), runner('CallRecorder.swift'));
  const folder = join(dir, 'voices');
  mkdirSync(folder);
  voice('make', '12', folder);
  const most = [1, 2, 3].map(() => Number(voice('open', join(folder, 'call.mp4'), '1', join(folder, 'v1.raw')))).sort((a, b) => a - b)[1];
  console.log('PERF|media1|a voice of 12 minutes opened in the mixer: the memory it takes to read it out of the recording, at most (a measurement, the middle one of three)|' + most + '|bytes');
  // Held whole it is 69 MB, three or four times over.
  assert.ok(most < 12 * 60 * 96000 / 2, most + ' bytes');
  voice('same', folder);
  voice('missed', folder);
});

test('a picture pasted', { skip }, () => {
  // Its own section of the file, with the file's own imports: the rest of it needs the rest of the app.
  const file = readFileSync(runner('DeskChannels.swift'), 'utf8');
  const section = file.split('  // MARK: Choosing pictures\n')[1].split('\n  // MARK: ')[0];
  const part = join(dir, 'DeskChannels.swift');
  writeFileSync(part, file.match(/^import .+$/gm).join('\n') + '\n\nfinal class DeskChannels {\n' + section + '\n}\n');
  const folder = join(dir, 'pasted');
  mkdirSync(folder);
  program('paste', part)(folder);
});

test('the iPhone reads and records a voice as the Mac does', () => {
  for (const file of ['Scribe.swift', 'CallRecorder.swift']) {
    assert.equal(readFileSync(join(app, 'ios/Runner', file), 'utf8'), readFileSync(runner(file), 'utf8'), file);
  }
});

test('and those files are ones an iPhone can be built with', { skip: sdk('iphoneos') ? false : 'needs a Mac with the iPhone\'s SDK' }, () => {
  const target = ['-sdk', run('xcrun', ['--sdk', 'iphoneos', '--show-sdk-path']).trim(), '-target', 'arm64-apple-ios16.0'];
  const folder = modules(join(dir, 'iphone'), 'Flutter', ...target);
  swiftc(...target, '-typecheck', '-I', folder, ...['Scribe.swift', 'CallRecorder.swift'].map(file => join(app, 'ios/Runner', file)));
});
