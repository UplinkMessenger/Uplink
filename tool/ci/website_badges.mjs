// Which CI badges the website serves: a label, a repository and a workflow for each. tool/release/deploy-badges.mjs
// sends this list to the server, where tool/ci/ci_badges.py draws them. tool/ci/badges.mjs draws a separate set.
import { projects } from '../../website/public/tests/projects.mjs';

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
