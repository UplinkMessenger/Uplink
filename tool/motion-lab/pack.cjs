// Bundle the local preview and its assets into a single offline HTML file.
const fs = require('fs'),
  path = require('path');
const dir = __dirname;
const read = (name) => fs.readFileSync(path.resolve(dir, name), 'utf8');
const asset = (name) =>
  'data:' +
  (name.endsWith('ttf') ? 'font/ttf' : name.endsWith('png') ? 'image/png' : 'image/webp') +
  ';base64,' +
  fs.readFileSync(path.resolve(dir, name)).toString('base64');
const styles = read('index.html')
  .replace(/<link rel="stylesheet" href="([^"]+)"\s*\/?>/g, (_, name) => '<style>' + read(name) + '</style>')
  .replace(/<script defer src="[^"]+"><\/script>/g, '')
  .replaceAll('../../apps/website/public/icon.png', asset('../../apps/website/public/icon.png'))
  .replaceAll('../../apps/website/public/art/uplink-logo.webp', asset('../../apps/website/public/art/uplink-logo.webp'))
  .replace(/\.\.\/\.\.\/assets\/fonts\/[a-zA-Z-]+\.ttf/g, asset);
const js = read('lab.js').replace(
  /const images = .*;/,
  () =>
    'const images = ' + JSON.stringify(['hero', 'desktop', 'calls'].map((n) => asset('../../apps/website/public/art/space/' + n + '.webp'))) + ';',
);
const licenses = [
  '../../LICENSE',
  '../../assets/fonts/OFL.txt',
  '../../packages/uplink_icons/PHOSPHOR_LICENSE',
  '../../packages/glacier/LICENSE',
]
  .map(read)
  .join('\n');
const out = styles.replace(
  '</body>',
  () => '<script>' + read('icons.js') + '</script>\n<script>' + js + '</script>\n<!--\n' + licenses + '\n-->\n</body>',
);
const destination = path.resolve(dir, '../../build/uplink-motion-lab.html');
fs.mkdirSync(path.dirname(destination), { recursive: true });
fs.writeFileSync(destination, out);
console.log(destination, Buffer.byteLength(out), 'bytes');
