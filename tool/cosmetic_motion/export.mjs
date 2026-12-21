// Export APNG masters and Flutter renditions. Run after rendering.
import { execFileSync } from 'node:child_process';
import { copyFileSync, mkdirSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';
const source = fileURLToPath(new URL('../../build/cosmetic_motion/', import.meta.url));
const target = fileURLToPath(new URL('../../tool/art/cosmetics/crystal-valley/', import.meta.url));
const assets = fileURLToPath(new URL('../../apps/uplink/assets/cosmetics/', import.meta.url));
const parts = [
  ['frame', 'frames', '552:696'],
  ['avatar', 'decorations', '384:384'],
  ['nameplate', 'nameplates', '460:115'],
];
for (const [name, folder, size] of parts) {
  const frames = join(source, name);
  const output = join(assets, folder, 'crystal-valley');
  mkdirSync(join(assets, folder), {recursive: true});
  mkdirSync(join(frames, 'small'), {recursive: true});
  const ffmpeg = (...args) => execFileSync('ffmpeg', [
    '-v', 'error', '-y', '-framerate', '24', '-i', '%03d.png', '-frames:v', '120', ...args,
  ], {cwd: frames, stdio: 'inherit'});
  const master = name + '.apng';
  ffmpeg('-plays', '0', '-f', 'apng', '-compression_level', '6', '-pred', 'paeth', join(source, master));
  copyFileSync(join(source, master), join(target, master));
  // Scale in premultiplied alpha so edges keep their colour when reduced.
  const filter = 'format=gbrap,premultiply=inplace=1,scale=' + size + ':flags=lanczos,unpremultiply=inplace=1,format=rgba';
  ffmpeg('-vf', filter, '-start_number', '0', 'small/%03d.png');
  const file = i => join(frames, 'small', String(i).padStart(3, '0') + '.png');
  copyFileSync(file(0), output + '.png');
  // 24 fps in whole milliseconds, exactly five seconds in each rendition.
  const times = [];
  const ms = i => Math.round(i * 1000 / 24);
  for (let i = 0; i < 120; i++) times.push('-d', String(ms(i + 1) - ms(i)), file(i));
  execFileSync('img2webp', ['-loop', '0', '-lossy', '-q', '84', '-m', '5', ...times, '-o', output + '.webp'], {stdio: 'inherit'});
}
