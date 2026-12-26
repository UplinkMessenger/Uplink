/**
 * What a browser asks for to draw the app's first screen, asked for as soon as the page can name it (tool/build/build-web.mjs,
 * step 6). Left to itself the app asks in turn, each answer naming the next file: the page, its loader, the app's
 * JavaScript, the list of fonts, the fonts, the stylesheets, and the list of assets.
 */

/**
 * The files the app always reads before its first frame, named from the build's own folder: the list of fonts, every
 * font on it ([families], the list itself, once the emoji sets are off it), the three stylesheets its look is made from
 * (packages/glacier AccentSheets.load), the list of assets and the core (native/core/dart/lib/src/door_web.dart). Not the engine, which the loader asks for by itself, nor
 * the words of a language, which only the browser's own settings name.
 */
export const earlyFiles = (families) => ['uplink_core.wasm', ...new Set([
  'FontManifest.json',
  ...families.flatMap((family) => family.fonts.map((font) => font.asset)),
  'packages/glacier/assets/css/tokens.css',
  'assets/css/ink.css',
  'assets/css/app.css',
  'AssetManifest.bin.json',
].map((asset) => `assets/${asset}`))];

const EMPTY = 'const early = [];';

/** [loader], the built flutter_bootstrap.js, asking for [files] by itself (web/flutter_bootstrap.js). */
export function loaderAsking(loader, files) {
  if (loader.split(EMPTY).length !== 2) throw new Error(`flutter_bootstrap.js does not hold its empty list, \`${EMPTY}\`, once.`);
  return loader.replace(EMPTY, () => `const early = ${JSON.stringify(files.map((file) => encodeURI(file)))};`);
}

/**
 * [page] asking for [script], the app's JavaScript, with its loader rather than after it. A link is right for this one
 * file: the loader runs it from a script element, and every browser gives that what the link brought. Safari does not
 * give fetch() what a link brought, and would bring the files above twice.
 */
export function pageAsking(page, script) {
  if (page.split('</head>').length !== 2) throw new Error('index.html does not end its head once.');
  return page.replace('</head>', () => `  <link rel="preload" as="script" href="${script}">\n</head>`);
}
