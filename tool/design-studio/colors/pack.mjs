// Run from the repo after test/studio/capture_colors.dart.
import {readFileSync, writeFileSync, statSync} from 'node:fs';
import {execFileSync} from 'node:child_process';

const dir = 'build/color-studies/';
const catalog = JSON.parse(readFileSync(dir + 'catalog.json', 'utf8'));
const scenes = ['messages', 'circle', 'settings'];
const src = (path, type) => 'data:image/' + type + ';base64,' + readFileSync(path).toString('base64');
function encode(id, scene) {
  const png = dir + id + '-' + scene + '.png';
  const webp = png.replace('.png', '.webp');
  if (!(statSync(webp, {throwIfNoEntry:false})?.mtimeMs > statSync(png).mtimeMs)) {
    execFileSync('cwebp', ['-quiet', '-z', '1', png, '-o', webp]);
  }
  return src(webp, 'webp');
}
// A classic script works from file:// without a local server or a JSON fetch.
// The project viewer loads only the images in use. The portable copy embeds them all.
function reviewData(image) {
  const frames = Array.from({length:catalog.length + 1}, (_, id) =>
    Object.fromEntries(scenes.map(scene => [scene, image(id, scene)])));
  return 'window.uplinkReview=' + JSON.stringify({catalog, frames}).replaceAll('<', '\\u003c') + ';';
}
const template = readFileSync(new URL('./review.html', import.meta.url), 'utf8');
const loader = '<script src="../../../build/color-studies/review.js"></script>';
if (!template.includes(loader)) throw Error('Missing local review script in review.html');
const html = template
  .replace('../../../apps/website/public/icon.png', () => src('apps/website/public/icon.png','png'))
  .replace(loader, () => '<script>' + reviewData(encode) + '</script>');
writeFileSync(dir + 'review.js', reviewData((id, scene) => '../../../' + dir + id + '-' + scene + '.webp'));
writeFileSync('build/uplink-color-studies.html', html);
console.log('Built build/uplink-color-studies.html');
