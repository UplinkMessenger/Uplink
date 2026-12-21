import { projects } from '../../apps/website/public/tests/projects.mjs';

const labels = {
  'keys-extension': 'Keys extension', unreal: 'Unreal', sdk: 'SDK', p2p: 'P2P',
  plugins: 'Plugin examples', voicefx: 'Voice FX',
};
export const badges = {
  uplink: { label: 'Uplink', repo: 'Uplink', workflow: 'pr-ci.yml' },
  'live-relays': { label: 'Live relays', repo: 'Uplink', workflow: 'live-relays.yml' },
  ...Object.fromEntries(Object.entries(projects).map(([repo, { title, workflow }]) =>
    [repo, { label: labels[repo] ?? title, repo, workflow }])),
};
