import { spawnSync } from 'node:child_process';
import { UPLINK, verifyReleaseSource } from './release_source.mjs';
import { desktopSha } from './built_ref.mjs';

export { UPLINK };
export const GLYPH = 'InfamousVague/glyph';
export const RUNS_IN = 'uplink';

/** The repository and the workflow file for [name] ('windows' or 'linux'), built [on] 'uplink' or 'glyph'. */
export const runnerFor = (on, name) => (on === 'uplink' ? { repo: UPLINK, workflow: `${name}.yml` } : { repo: GLYPH, workflow: `messaging-${name}.yml` });

/** What a Windows build needs of a repository's secrets to sign (the workflow's own test, and what its steps read). */
export const SIGNING_SECRETS = ['AZURE_TENANT_ID', 'AZURE_CLIENT_ID', 'AZURE_SIGNING_ENDPOINT', 'AZURE_SIGNING_ACCOUNT', 'AZURE_SIGNING_PROFILE'];

/**
 * Which of [SIGNING_SECRETS] UplinkMessenger/Uplink lacks: none where a Windows build there would be signed. Null
 * where the repository's secrets could not be listed (their names alone are read; a secret's value never is).
 */
export function signingLacks() {
  return secretsLack(UPLINK, SIGNING_SECRETS);
}

/**
 * The keys the app is built with (the workflows' --dart-defines): a build without one goes out quietly lacking what it
 * names. Without WALLETCONNECT_PROJECT_ID the wallet says "Not available here" (lib/wallet/wallet.dart projectId), as
 * every Windows and Linux build from glyph did until 2026-12-11, since glyph had never been given it.
 */
export const APP_SECRETS = ['WALLETCONNECT_PROJECT_ID'];

/** Keys a build goes on without, said aloud: Klipy's (previews of klipy.com links only) and PostHog's (counts). Matt,
 * 2026-12-11, of Klipy's: "Just wallet connect for now". */
export const APP_SECRETS_WISHED = ['KLIPY_APP_KEY', 'POSTHOG_KEY'];

/** Which of [names] [repo] lacks among its secrets (their names alone are read); null where they could not be listed. */
export function secretsLack(repo, names) {
  const r = spawnSync('gh', ['secret', 'list', '--repo', repo, '--json', 'name'], { encoding: 'utf8' });
  if (r.status !== 0) return null;
  const there = new Set(JSON.parse(r.stdout || '[]').map((s) => s.name));
  return names.filter((name) => !there.has(name));
}

/**
 * Starts the build of [versionName] ([versionCode]) for [name] and gives `{ run, repo, sha }`: the run's id, the
 * repository it runs in and the commit it must be of ([finished] holds it to it).
 * [out] runs a command for what it prints and stops the release where it fails; [fail] stops it with words.
 */
export async function started({ root, on, name, versionName, versionCode, noP2p, ref, expected, rebuild, out, say, fail }) {
  const { repo, workflow } = runnerFor(on, name);
  // Never a build that lacks one of the app's keys: it would install and run, and only its users would find out.
  const lacks = secretsLack(repo, APP_SECRETS);
  if (lacks === null) fail(`${repo}'s secrets could not be listed (gh secret list): not built, since a build without the app's keys can't be told apart.`);
  if (lacks.length) fail(`${repo} has no ${lacks.join(', ')} among its secrets: not built. Add ${lacks.length === 1 ? 'it' : 'them'} (gh secret set <name> --repo ${repo}), then run this again.`);
  const short = secretsLack(repo, APP_SECRETS_WISHED) ?? [];
  if (short.length) say(`  ${repo} has no ${short.join(', ')}: built without ${short.length === 1 ? 'it' : 'them'}.`);
  let sha = null;
  let at = ref ?? 'main';
  if (on === 'uplink') {
    sha = verifyReleaseSource(root);
    at = 'main';
  } else {
    sha = desktopSha(root, repo, at);
  }
  if (expected && sha !== expected) fail('The desktop source has moved since this release started.');
  const result = out('gh', ['workflow', 'run', workflow, '--repo', repo, '--ref', at, '-f', `version=${versionName}`, '-f', `build=${versionCode}`,
    ...(noP2p ? ['-f', 'p2p=no'] : []), ...(rebuild ? ['-f', 'rebuild_native=true'] : [])]);
  const run = result.match(/\/actions\/runs\/(\d+)/)?.[1];
  if (!run) fail('No run URL returned. Resume with --run <id> from GitHub Actions to avoid selecting another build.');
  return { run, repo, sha };
}

/**
 * Waits for [run] in [repo] to end. Stops the release where it did not succeed, or, where [sha] is given, where it
 * was a build of another commit than [sha]. [what] names the build in the words that stop it ("Windows").
 */
export async function finished({ run, repo, sha, what, out, fail, sleep }) {
  for (;;) {
    const r = JSON.parse(out('gh', ['run', 'view', run, '--repo', repo, '--json', 'status,conclusion,headSha']));
    if (r.status === 'completed') {
      if (r.conclusion !== 'success') fail(`The ${what} build ended ${r.conclusion}: gh run view ${run} --repo ${repo} --log-failed`);
      if (sha && r.headSha !== sha) fail(`The ${what} build was of ${String(r.headSha).slice(0, 9)}, not of this release (${sha.slice(0, 9)}): ${repo}'s main moved before it started. Nothing was published.`);
      return;
    }
    await sleep(20000);
  }
}
