// Standalone, offline review. The three layouts come from render_test.dart.
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { icons } from './icons.mjs';

const file = (path) => new URL(path, import.meta.url);
const text = (path) => readFileSync(file(path), 'utf8');
const data = (path, type = 'image/webp') => 'data:' + type + ';base64,' + readFileSync(file(path)).toString('base64');
const root = '../../../';
const out = root + 'build/stardust/';
const art = root + 'apps/uplink/assets/art/';
const layouts = JSON.parse(text(out + 'layouts.json'));
for (const [name, layout] of Object.entries(layouts)) layout.src = data(out + name + '.png', 'image/png');
layouts.Icon = { width: 320, height: 320, x: 30, y: 30, art: 260 };
const designs = [
  { name: 'Jewel', main: [42, 55, .81], small: [81, 21, .33], src: data(art + 'stardust.webp') },
  ...icons.map(({ svg, ...icon }) => ({ ...icon, src: 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(svg) })),
];
const current = designs.findIndex((design) => design.name === 'Jewel');
if (designs[current].src !== data(root + 'apps/website/public/art/stardust.webp')) {
  throw Error('The app and the website must use the same Stardust artwork.');
}
const lib = root + 'packages/uplink_icons/';
const dart = text(lib + 'lib/lucide.g.dart') + text(lib + 'lib/lucide_more.dart');
const paths = new Map(
  Array.from(dart.matchAll(/const _?(\w+) = LucideIcon\.phosphor\('[^']+', '[^']*', '([^']*)'\)/g), (m) => [
    m[1],
    m[2],
  ]),
);
const symbols = 'download eye rotateCcw play pause feather sparkles atom wandSparkles chevronDown'
  .split(' ')
  .map((name) => {
    if (!paths.has(name)) throw Error('Missing icon ' + name);
    return '<symbol id="i-' + name + '" viewBox="0 0 256 256"><path d="' + paths.get(name) + '"/></symbol>';
  })
  .join('');
const parts = {
  logo: data(root + 'apps/website/public/icon.png', 'image/png'),
  symbols,
  licenses: [lib + 'PHOSPHOR_LICENSE', root + 'apps/uplink/assets/fonts/OFL.txt'].map(text).join('\n'),
  css: text(root + 'apps/website/public/stardust.css') + text('studio.css')
    .replace('Inter.ttf', () => data(root + 'apps/uplink/assets/fonts/InterVariable-latin.ttf', 'font/ttf'))
    .replace('sky.webp', () => data(art + 'stardust-sky.webp')),
  assets: JSON.stringify({ layouts, designs, current }),
  script: text(root + 'apps/website/public/stardust.js') + '\n' + text('motion.js') + '\n' + text('studio.js'),
};
const html = text('template.html').replace(/{{(\w+)}}/g, (_, key) => parts[key]);
mkdirSync(file(out), { recursive: true });
writeFileSync(file(out + 'index.html'), html);
console.log('Built ' + file(out + 'index.html').pathname);
