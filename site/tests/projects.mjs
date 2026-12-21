import { colors, dateLabel, totals } from './banner.mjs';

// One allowlist for the website, offline artwork and the status publisher.
export const projects = Object.fromEntries([
  ['glacier-flutter', 'Glacier', 'Flutter UI', 'north', 'cube', 'test.yml', 'developer/architecture'],
  ['team-plugins', 'Team plugins', 'Official collection', 'sunset', 'rocket', 'check.yml', 'plugins'],
  ['uplink-bridges', 'Bridges', 'Connected accounts', 'orbit', 'globe', 'check.yml', 'networks'],
  ['uplink-crypto', 'Crypto', 'Dart', 'vault', 'lock', 'test.yml', 'under_the_hood'],
  ['uplink-docs', 'Docs', 'Guides & books', 'garden', 'atlas', 'ci.yml', ''],
  ['uplink-icons', 'Icons', 'Flutter', 'stars', 'heart', 'test.yml', 'developer/architecture'],
  ['uplink-keys-extension', 'Keys', 'Browser extension', 'night', 'key', 'check.yml', 'browser-extension'],
  ['uplink-notes', 'Notes', 'Flutter editor', 'garden', 'quill', 'test.yml', 'notes'],
  ['uplink-p2p', 'Peer to peer', 'Rust', 'north', 'dish', 'test.yml', 'routes'],
  ['uplink-plugin-kit', 'Plugin kit', 'Dart', 'stars', 'plug', 'test.yml', 'plugin-quick-start'],
  ['uplink-plugins', 'Plugins', 'Examples', 'ember', 'gear', 'ci.yml', 'build-a-plugin'],
  ['uplink-relay', 'Relay', 'Self-hosting', 'orbit', 'telescope', 'tests.yml', 'self-hosting'],
  ['uplink-routes', 'Routes', 'Local networks', 'deep', 'compass', 'test.yml', 'routes'],
  ['uplink-sdk', 'Chat SDK', 'Developer tools', 'night', 'terminal', 'test.yml', 'sdk'],
  ['uplink-unity', 'Unity', 'Game chat', 'sky', 'controller', 'ci.yml', 'sdk'],
  ['uplink-unreal', 'Unreal Engine', 'Game chat', 'ember', 'controller', 'ci.yml', 'sdk'],
  ['uplink-voice', 'Voice', 'Calls & recording', 'stars', 'headphones', 'test.yml', 'calls'],
  ['uplink-voicefx', 'Voice FX', 'Audio effects', 'sunset', 'mic', 'test.yml', 'calls'],
].map(([repo, title, section, scene, prop, workflow, docs]) =>
  [repo, { title, section, scene, prop, workflow, docs: '/docs/' + (docs ? docs + '/' : '') }]));

export const projectFeed = 'https://raw.githubusercontent.com/UplinkMessenger/Uplink/project-status/';

// The workflow conclusion is authoritative. Even if all visible steps passed,
// a cancelled run or a failure during cleanup must never get a green badge.
export function status(report) {
  if (report.conclusion === 'success') return ['Passed', colors.passed];
  if (report.conclusion === 'failure') return ['Failed', colors.failed];
  if (report.conclusion === 'cancelled') return ['Cancelled', colors.deferred];
  return ['Check run', colors.deferred];
}

export function drawProject(report, background) {
  const { repo, sha, ended, rows } = report;
  if (!Object.hasOwn(projects, repo) || !/^[a-f0-9]{40}$/.test(sha) ||
      !/^data:image\/webp;base64,[a-zA-Z0-9+/]+=*$/.test(background)) {
    throw Error('Invalid project image input');
  }
  const [label, color] = status(report);
  const counts = totals(rows);
  const count = Object.values(counts).reduce((sum, n) => sum + n, 0);
  const steps = count ? `${counts.passed}/${count} ${count === 1 ? 'step' : 'steps'} passed` : 'No steps reported';
  const date = dateLabel(ended);
  const revision = sha.slice(0, 7);
  // Dynamic SVG strings come only from the catalog, status labels, dates,
  // integer counts and a validated SHA. Job and step names stay in the table.
  return `<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="1200" height="480" viewBox="0 0 1200 480" role="img">
<title>Uplink ${projects[repo].title} · main CI · ${label} · ${steps} · ${date} · ${revision}</title>
<style>.small{display:none}@media(max-width:540px){.large{display:none}.small{display:inline}}</style>
<defs><clipPath id="frame"><rect width="1200" height="480" rx="30"/></clipPath></defs>
<g clip-path="url(#frame)">
<image width="1200" height="480" xlink:href="${background}"/>
<rect x="36" y="370" width="1128" height="82" rx="24" fill="#060d2c" fill-opacity=".91" stroke="#d0dcff" stroke-opacity=".35" stroke-width="1.5"/>
<g font-family="Inter,Arial,sans-serif" font-size="29" font-weight="600" fill="#e6edff">
<circle cx="76" cy="411" r="12" fill="${color}"/>
<g class="large"><text x="103" y="421" fill="${color}" font-weight="700">CI · ${label}</text>
<path d="M320 392v38M724 392v38" stroke="#9baee0" stroke-opacity=".4" stroke-width="2"/>
<text x="522" y="421" text-anchor="middle">${steps}</text>
<text x="1130" y="421" text-anchor="end" font-size="27" fill="#d1dafa">${date} · ${revision}</text>
</g>
<g class="small" font-size="39">
<text x="103" y="425" fill="${color}">CI · ${label}</text>
<text x="584" y="425" text-anchor="middle">${count ? counts.passed + '/' + count + (count === 1 ? ' step' : ' steps') : 'No steps'}</text>
<text x="1125" y="425" text-anchor="end">${date}</text>
</g></g></g></svg>\n`;
}
