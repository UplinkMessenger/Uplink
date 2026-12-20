import { readFileSync } from 'node:fs';

// Art in a 100 × 100 square. Register the two centres so the highlights follow each cut.
const gold = 'fffad1 ffb426 ffdf73 d96110 ffa82b ffe995 ffb529 fffff0';
const pastel = 'a6fdff 816af5 ffd570 ff6299 ffa8cb 9156df ffe794 ffffff';
const vivid = '46e5ff 6860ee ffd06b ee2454 ff85af 913adb ffe480 fffdff';
const frost = 'd5ffff 409cf0 94ffff 6854fc d1a7ff 6192ea 75f5ff f1ffff';
const peach = 'fff6b0 ff993b ffc993 e44059 ff9893 d54f83 ffd281 fff1d1';
const pearl = 'fff6b3 f8bb48 ffd966 e87917 ffbf2e fff9bc ffb539 ffffee';
const path = (d, fill) => '<path d="' + d + '" fill="' + fill + '"/>';
const at = (x, y, k, body, turn = 0) =>
  '<g transform="translate(' + x + ' ' + y + ') rotate(' + turn + ') scale(' + k + ')">' + body + '</g>';
const bead = (x, y, r = 2.7) => '<circle cx="' + x + '" cy="' + y + '" r="' + r + '" fill="url(#gold)"/>';
const glint = (r, fill = '#fffbe7') =>
  at(0, 0, r / 50, path('M0 -50Q6 -8 50 0Q6 8 0 50Q-6 8 -50 0Q-6 -8 0 -50Z', fill));
function star(radius, waist, palette, curve = 0) {
  const colors = palette.split(' ');
  const t = waist * radius,
    c = t + curve * radius,
    d = t - curve * radius;
  const first = 'M0 ' + -radius + ' Q' + c + ' ' + -d + ' ' + t + ' ' + -t;
  const second = 'M' + t + ' ' + -t + ' Q' + d + ' ' + -c + ' ' + radius + ' 0';
  let faces = '';
  for (let n = 0; n < 4; n++) {
    faces += at(
      0,
      0,
      1,
      path(first + 'L0 0Z', '#' + colors[2 * n]) + path(second + 'L0 0Z', '#' + colors[2 * n + 1]),
      90 * n,
    );
  }
  // The underlay prevents subpixel seams between adjacent facets.
  const edges = [
    [1, -1],
    [1, 1],
    [-1, 1],
    [-1, -1],
  ].map(([x, y], n) => {
    const [a, b] = n % 2 ? [d, c] : [c, d];
    return (
      'Q' +
      x * a +
      ' ' +
      y * b +
      ' ' +
      x * t +
      ' ' +
      y * t +
      ' Q' +
      x * b +
      ' ' +
      y * a +
      ' ' +
      (n % 2 ? '0 ' + y * radius : x * radius + ' 0')
    );
  });
  return path('M0 ' + -radius + edges.join('') + 'Z', '#' + colors[1]) + faces;
}
function crystal(palette, waist = 0.35, inside = 0.82, core = 0.4, curve = 0) {
  return (
    star(50, waist, gold, curve) +
    star(50 * inside, waist, palette, curve) +
    star(50 * core, 0.34, pearl, curve) +
    glint(11)
  );
}
const little = star(50, 0.29, gold) + glint(20);
const arc = path('M2 72C4 84 70 52 91 21C85 46 0 101 2 72', 'url(#gold)');
const trail =
  path('M4 93Q11 49 50 34L59 51Q18 59 4 93', 'url(#tail)') + path('M17 94Q25 76 45 67Q24 82 17 94', 'url(#gold)');
const cuts = [
  ['Daybreak', [41, 58, 0.79, crystal(vivid, 0.37, 0.83, 0.45)], [78, 22, 0.392, star(50, 0.38, pearl) + glint(24)]],
  [
    'Twilight',
    [40, 58, 0.75, crystal(frost, 0.345, 0.88, 0.36)],
    [77, 24, 0.411, crystal(peach, 0.32, 0.74, 0.38)],
    bead(57, 11, 2),
  ],
  [
    'Halo',
    [42, 56, 0.8, crystal(vivid, 0.305, 0.8, 0.39)],
    [82, 19, 0.31, little],
    path('M2 75C-1 66 28 45 74 26Q31 47 2 75', 'url(#gold)'),
    arc,
  ],
  ['Honey', [42, 57, 0.81, crystal(peach, 0.365, 0.81, 0.49, -0.14)], [79, 21, 0.37, little], bead(59, 11, 2.6)],
  [
    'Twins',
    [33, 67, 0.61, crystal(vivid, 0.36, 0.83, 0.36)],
    [67, 33, 0.61, crystal(pastel, 0.35, 0.82, 0.4)],
    bead(31, 16) + bead(71, 81),
  ],
  ['Wish', [48, 51, 0.756, crystal(pastel, 0.325, 0.76, 0.51), 12], [84, 15, 0.277, little], trail + bead(21, 35, 2.3)],
  [
    'Magnolia',
    [42, 56, 0.806, star(50, 0.45, gold, -0.21) + star(40, 0.44, pastel, -0.2) + glint(29) + glint(13, '#ffb029')],
    [81, 20, 0.31, star(50, 0.43, pearl, -0.16)],
    bead(18, 21, 3),
  ],
  [
    'Corona',
    [42, 56, 0.821, at(0, 0, 0.74, star(50, 0.28, vivid), 45) + crystal(pastel, 0.28, 0.8, 0.49)],
    [82, 19, 0.316, little],
    bead(63, 8, 2.2),
  ],
];
const defs =
  '<defs><linearGradient id="gold" x2=".42" y2="1"><stop stop-color="#ffffda"/><stop offset=".54" stop-color="#ffdb70"/><stop offset="1" stop-color="#ea801b"/></linearGradient><linearGradient id="tail" x1=".75" x2="0" y2="1"><stop stop-color="#fca3ed"/><stop offset=".45" stop-color="#9f68ff"/><stop offset=".8" stop-color="#7fefff"/><stop offset="1" stop-color="#ffefb1"/></linearGradient></defs>';
export const icons = cuts.map(([name, main, small, back = '', front = '']) => ({
  name,
  main: main.slice(0, 3),
  small: small.slice(0, 3),
  svg:
    '<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 100 100" role="img" aria-label="Gemini ' +
    name +
    '">' +
    defs +
    back +
    at(...main) +
    front +
    at(...small) +
    '</svg>',
}));
icons.unshift({
  name: 'Original',
  main: [42, 55, 0.816],
  small: [81, 21, 0.3072],
  svg: readFileSync(new URL('original.svg', import.meta.url), 'utf8'),
});
