// llamadart 0.26.2 throws on the explicit empty iOS runtime list in pubspec.yaml.
// Patch only a disposable local copy. Qwen is disabled on iOS and Apple Intelligence
// uses the system API. Remove this workaround when the pinned hook supports "none".
import { cpSync, existsSync, readFileSync, writeFileSync, unlinkSync, mkdirSync } from 'node:fs';
import { resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
const file = 'pubspec_overrides.yaml';
const dir = 'build/ios/llamadart-ios';
const geoDir = 'build/ios/geolocator-foreground';
// This file replaces every override in pubspec.yaml, so it repeats them.
const override = `dependency_overrides:
  uplink_icons:
    path: packages/uplink_icons
  glacier:
    path: packages/glacier
  uplink_crypto:
    path: packages/uplink_crypto
  llamadart:
    path: ${dir}
  geolocator_apple:
    path: ${geoDir}
`;
if (process.argv[2] === 'restore') {
  if (existsSync(file) && readFileSync(file, 'utf8') === override) unlinkSync(file);
} else {
  if (existsSync(file)) throw Error('An existing pubspec_overrides.yaml needs to be preserved. Use a clean release checkout.');
  const config = resolve('.dart_tool/package_config.json');
  const packages = JSON.parse(readFileSync(config, 'utf8')).packages;
  const pkg = packages.find(p => p.name === 'llamadart');
  if (!pkg) throw Error('Run flutter pub get before preparing the iOS hook.');
  const root = fileURLToPath(new URL(pkg.rootUri, pathToFileURL(config)));
  if (!/^version: 0\.26\.2\s*$/m.test(readFileSync(resolve(root, 'pubspec.yaml'), 'utf8'))) {
    throw Error('Review the iOS native runtime override for this version of llamadart.');
  }
  const before = readFileSync(resolve(root, 'hook/build.dart'), 'utf8');
  const anchor = '    var selectedRuntimes = appleSpmRuntimes == null';
  if (before.split(anchor).length !== 2) throw Error('Unexpected llamadart build hook.');
  mkdirSync(dir, { recursive: true });
  for (const item of ['pubspec.yaml', 'LICENSE', 'lib', 'hook']) {
    cpSync(resolve(root, item), resolve(dir, item), { recursive: true });
  }
  writeFileSync(resolve(dir, 'hook/build.dart'), before.replace(anchor,
    '    if (code.targetOS == OS.iOS && configuredRuntimes.isEmpty) return;\n' + anchor));
  // Apple's Swift package resolver can evaluate Package.swift without the shell's
  // BYPASS_PERMISSION_LOCATION_ALWAYS flag. Pin that option in the temporary iOS
  // copy so a one-time map pin cannot link background authorization (ITMS-90683).
  const geo = packages.find(p => p.name === 'geolocator_apple');
  if (!geo) throw Error('Run flutter pub get before preparing the location plugin.');
  const geoRoot = fileURLToPath(new URL(geo.rootUri, pathToFileURL(config)));
  const manifest = 'darwin/geolocator_apple/Package.swift';
  const source = readFileSync(resolve(geoRoot, manifest), 'utf8');
  const setting = '.define("BYPASS_PERMISSION_LOCATION_ALWAYS", to: bypassLocationAlways)';
  if (!/^version: 2\.5\.0\s*$/m.test(readFileSync(resolve(geoRoot, 'pubspec.yaml'), 'utf8')) ||
      source.split(setting).length !== 2) {
    throw Error('Review the location opt-out for this version of geolocator_apple.');
  }
  mkdirSync(geoDir, { recursive: true });
  for (const item of ['pubspec.yaml', 'LICENSE', 'lib', 'darwin']) {
    cpSync(resolve(geoRoot, item), resolve(geoDir, item), { recursive: true });
  }
  writeFileSync(resolve(geoDir, manifest), source.replace(setting,
    '.define("BYPASS_PERMISSION_LOCATION_ALWAYS", to: "1")'));
  writeFileSync(file, override, { flag: 'wx' });
}
