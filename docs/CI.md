# Continuous Integration and Workflow Security

This document describes the repository's GitHub Actions workflows in [`.github/workflows/`](../.github/workflows), their
least-privilege security model, pinned toolchains, and PR verification gates.

For the separate code-quality, unit-coverage, and security-scanner reporting pipelines published from `InfamousVague/glyph`,
see [`docs/QUALITY.md`](QUALITY.md) and [`tool/ci/`](../tool/ci).

## Website CI badges

The README links to each workflow and embeds its SVG from
[Uplink](https://uplinkmessenger.com/ci-badges/uplink.svg). The site checks completed
runs on main in GitHub's newest-first order, skipping cancellations and pull requests.
A failed run replaces an earlier success. Neutral and skipped runs have separate labels.

Run `node tool/release/deploy-badges.mjs` from a deployment checkout after changing the
generator or inventory. The server reads public metadata without a token. Its
`uplink-badges.timer` checks every minute for due updates. Uplink refreshes every
4 minutes, live relays every 12, and companion repos every 45 to stay within the
public API budget. On API errors the last result remains for up to two hours
since the last good check, then shows stale. An initial outage shows unknown.
Inspect `journalctl -u uplink-badges.service` and `/var/lib/uplink-badges/state.json`
for the source run IDs. GitHub's image proxy may cache previews.

Test with `python3 -B -m unittest tool.ci.test_badges` and
`node --test tool/ci/workflow_inventory.test.mjs`.

## Security model

Every workflow in `.github/workflows/` follows four baseline rules aligned with
[GitHub's secure-use guidance](https://docs.github.com/en/actions/reference/security/secure-use) and the `zizmor` checks
in `tool/ci/security.mjs`:

1. **Least-privilege permissions per job.** Workflows default to `permissions: {}` or `permissions: contents: read`.
   Write scopes are granted only to the specific publishing or signing job that requires them:

   | Workflow | Top-level | Jobs with elevated permissions |
   | --- | --- | --- |
   | `pr-ci.yml` | `contents: read` | None (strictly read-only; safe for fork PRs) |
   | `live-relays.yml` | `contents: read` | Only `publish` has `contents: write` for the generated `readme-status` branch |
   | `project-status.yml` | `contents: read` | Only `publish` has `contents: write` for the generated `project-status` branch |
   | `relay.yml` | `{}` | `release`: `contents: write`; `image`: `contents: read`, `packages: write`; `names`: `packages: write` (`check` and `program` get `contents: read` only) |
   | `admin.yml` | `{}` | `windows`: `contents: read`, `id-token: write` (`linux` gets `contents: read`; `try-linux` gets `{}`) |
   | `windows.yml` | `{}` | `installer`: `contents: read`, `id-token: write` |
   | `linux.yml` | `{}` | None (`package`: `contents: read`; `try`: `{}`) |
   | `p2p-core.yml` | `contents: read` | None |
   | `helpers-check.yml` | `contents: read` | None |
   | `windows-video-check.yml` | `contents: read` | None |

2. **Immutable SHA pinning.** Every external `uses:` reference in `.github/workflows/` is pinned to a verified 40-character Git
   commit SHA (dereferenced from annotated tags via `git ls-remote --tags`), with the corresponding version tag noted in
   an inline comment.
3. **No persisted git credentials.** Every `actions/checkout` sets `persist-credentials: false` so `GITHUB_TOKEN` is not
   written into `.git/config`.
4. **No script template injection.** Untrusted inputs, outputs, and secrets are passed through `env:` variables rather
   than interpolated directly inside shell `run:` scripts.

Release signing and client verification checks remain unchanged: desktop update signature verification
(`apps/uplink/lib/desktop/updates.dart`) and downloaded helper SHA-256 pin verification (`apps/uplink/lib/inbox/helper_store.dart`,
`.github/workflows/helpers-check.yml`) continue to gate shipped binaries.

## Pinned SDKs and toolchains

PR and release workflows use the same pinned toolchains so PR checks match release builds:

| Stack | Pinned version | Used for |
| --- | --- | --- |
| Flutter (`stable`, includes Dart `3.13.5`) | `3.47.6` | `apps/uplink`, `apps/admin`, `apps/relay`, `apps/relay/headless` (uses Flutter's bundled `dart`), and Flutter packages (`glacier`, `uplink_icons`, `uplink_routes`, `uplink_voice`, `uplink_notes`) |
| Dart | `3.11.6` | `relay` server and compatible pure-Dart packages (`uplink_crypto`, `uplink_plugin_kit`) |
| Rust (`native/p2p`) | `1.94.1` (`native/p2p/rust-toolchain.toml`) | `native/p2p` (`rustup toolchain install --no-self-update`) |

## Uplink CI and repository badges

The [status table](../README.md#ci-status) links to the main-branch runs of every public repository. Each badge reads the named GitHub Actions workflow directly. The SDK exercises a local relay, the engine bindings run standalone identity tests, and the docs build renders both readers and compiles SDK examples. Engine editor and device testing remain separate.

[Uplink CI](../.github/workflows/pr-ci.yml) runs the entire matrix on pushes to `main` and on manual dispatch with `run_all`. On pull requests a lightweight
`changes` job inspects the PR diff (`git diff --name-only HEAD^1 HEAD`) and selects only the affected projects plus
their local dependents, without relying on third-party filter actions. Each new push to a PR supersedes its unfinished run.
On `main`, the running matrix finishes before the newest pending revision starts. This keeps coverage and timing
reports available when pushes arrive faster than a full run can finish.

Static analysis fails on errors and warnings while keeping info-level diagnostics non-fatal (`--no-fatal-infos` for
Flutter; default `--fatal-warnings` / `--no-fatal-infos` for Dart). Every project with a committed `pubspec.lock` resolves
with `--enforce-lockfile` where supported.

- Four offline VM shards use the tested native P2P library, a generated FFmpeg seek clip, libmpv and compiled Teams and Google Chat adapters. Chrome runs the browser-only tests separately under both autoplay policies. The real-model and published-helper suites still need the [native test setup](TESTING.md#run-the-native-and-helper-checks-without-skips).
- A macOS worker runs the native file channel, voice recording, media playback, Telegram import, TDLib shutdown and CommonCrypto suites. It verifies the app's pinned TDLib and media frameworks and fails on any skipped case. Both Linux and Mac exercise every media fixture against Uplink. For the unrestricted player, both require the shared playlist controls and the bundled Mac version must also follow the complete reference set.
- The coverage job merges the four Linux LCOV files and Mac coverage with an import-only run to include untouched files. Every inventoried render method and every measured UI line must run. Missing executable file data also fails the job. The `ui-coverage` artifact lists missed lines even when the check fails.
- The performance job compares both versions on one runner in three fixed blocks. Within each block each version goes first once and second once. A process measures 15 mounts per layout, so each block compares 30 mounts per version. This balances changes in runner speed over time. Theme fixtures use the same order within a block, with the usual order for the first block and two fixed shuffle seeds for the others. Each pass times one mount per theme screen. All 12 processes are scheduled in advance. Any failed command stops the job. The report shows the median and nearest-rank p90 of all 90 mounts per version and the alerts for each block. A missing layout or incomplete block fails. A slowdown fails if at least two blocks exceed both 20% and 1 ms for the median, or at least two exceed both 40% and 2 ms for p90. All 90 mounts together must agree, with a median more than 15% slower or a p90 more than 40% slower. Before judging, the job takes out one-off machine slowness: how much slower the middle screen of one measurement ran than in most of the six. A slowdown that most measurements share is the app's own and stays in, so a change that slows every screen still fails. The report lists what was taken out, and its times are as measured. All raw measurements are in `screen-performance`. Manual runs compare against current main.
- When both checkouts have identical benchmark inputs, CI labels the comparison an A/A control. All 12 measurements still run. Repeated differences produce a warning and appear in the report. Incomplete samples, mismatched layouts or versions, and incompatible runners still fail.
- Each process records its loaded Dart test sources after timing. The `screen-performance` artifact includes the 12 lists of relative paths. All 12 must agree before CI can classify a control. Missing or inconsistent inventories keep the normal regression gate active. The job copies `test/support/ci_benchmark.dart` into the base checkout to give each pair the same fixture order. CI compares the actual bytes of that one shared file in both working directories. Each side keeps its own screens and fixtures.
- CI compares Git paths, modes and content IDs, excluding README text and images, this guide, the workflow definition and the comparison tool. For existing `test/*_test.dart` and `test/support/*.dart` files in the app, CI disregards content changes only when the files are absent from all six source lists. Changes to app code, loaded fixtures, dependencies, assets, the pinned website or the set of test paths use the normal gate. Standalone `--blocks` comparisons always enforce the timing limits.
- [Live relays](../.github/workflows/live-relays.yml) runs daily at 02:27 UTC, on manual dispatch from main, and on publication of a `v` app release at its tagged commit. It never runs on PRs. Release, scheduled and default manual runs cover all 152 cases on 20 relays with synthetic accounts and media. The 21 Files checks use three temporary spaces, including the drive. To conserve the daily creation quota, a manual run can clear `include_files` and run the other 131 cases. No test is retried. The report keeps `clean` false for a partial run even when every selected case passes. Only the result summary is uploaded.

### README test results

The [test page](https://uplinkmessenger.com/tests/) and the README use [one renderer](../apps/website/public/tests/banner.mjs).
The read-only fleet job uploads `result.json`. The publisher matches each test by file and name against
`tool/ci/live_cases.json` at the tested commit. It publishes two self-contained SVGs and a filtered
`latest.json` together on the [readme-status branch](https://github.com/UplinkMessenger/Uplink/tree/readme-status).
No logs or failure details are copied. Each mark follows inventory order within its suite.
Failed tests remain visible. Missing or skipped tests are marked missing. An invalid or absent report
leaves the last dated image in place. The page checks once a minute while visible. GitHub may cache the images.

To preview a run locally, set `GITHUB_RUN_ID` and `GITHUB_SHA` to its numeric run ID and full commit,
then run `node tool/ci/readme_header.mjs result.json build/readme-status path/to/live_cases.json`.
Use the inventory from that commit. Run `node tool/serve-site.mjs` and open `/tests/` to see the page
against the published data. Include `apps/website/public/tests/` in site deployments when changing the renderer.

### Project matrix

| Target | Runner / SDK | Triggered by | Checks run |
| --- | --- | --- | --- |
| **Flutter client** (`app-analyze`, `app-test`) | `ubuntu-24.04`, Flutter `3.47.6` | `apps/uplink/`, `tool/`, `services/relay/`, `packages/`, `native/`, companion apps, the website pin, docs and contracts | `flutter pub get --enforce-lockfile`, `flutter analyze --no-pub --no-fatal-infos lib test`, and 4 parallel shards running every non-live `test/**/*_test.dart` (`TZ=UTC`; root `test/flutter_test_config.dart` enables `OffTheMac` on Linux). |
| **Native compute** (`windows-compute`, `mac-native`) | `windows-latest`, `macos-26`, Flutter `3.47.6` and Rust `1.94.1` | Compute library, Flutter hook, history, files, topics, native tests, package manifest or PR workflow | Load the actual Flutter native asset and test each operation. Linux runs all Rust unit tests through `app-analyze` and exercises the Dart paths in the Flutter shards. See [device checks](rust-port/native-compute.md). |
| **Relay server** (`relay`) | `ubuntu-24.04`, Dart `3.11.6` | `services/relay/`, `.github/workflows/relay.yml` | `dart pub get --enforce-lockfile`, `dart analyze lib bin test`, full `TZ=UTC dart test -j 2 --timeout 4x`, `TZ=Europe/Rome dart test test/stardust_locks_test.dart test/handles_utc_date_test.dart`, and `dart compile exe bin/relay.dart` + `timeout 10 ... --help` smoke check in a temp dir. |
| **Admin app** (`apps/admin`) | `macos-26`, Flutter `3.47.6` | `apps/admin/`, `apps/uplink/`, `.github/workflows/admin.yml`, shared app deps | `flutter pub get --enforce-lockfile`, `flutter analyze --no-pub --no-fatal-infos`, and full `flutter test --no-pub` (including macOS golden screenshots). |
| **Relay window app** (`apps/relay`) | `ubuntu-24.04`, Flutter `3.47.6` | `apps/relay/`, shared app deps | `flutter pub get --enforce-lockfile`, `flutter analyze --no-pub --no-fatal-infos`, and full `flutter test --no-pub`. |
| **Relay headless app** (`apps/relay/headless`) | `ubuntu-24.04`, Flutter `3.47.6` (bundled Dart) | `apps/relay/headless/`, shared app deps | `flutter pub get --enforce-lockfile`, `dart analyze`, `dart test`, and `dart build cli -t bin/uplink_relay.dart` + `timeout 10 ... help` smoke check. Uses Flutter's bundled Dart (`3.13+` for `qr ^4.0.1` and transitive Flutter plugin resolution) and `dart build cli` (required for transitive build hooks in `llamadart` and `objective_c`). |
| **Packages** (local packages and pinned Notes) | `ubuntu-24.04` or `macos-26` for `uplink_notes` and `uplink_voice` | Own folder or local upstream package, plus the app manifest and lockfile for Notes | Analyze all packages. Check out the locked Notes revision with the app’s Glacier and Icons overrides. Run `dart test` on Dart 3.11.6 for `uplink_crypto` and `uplink_plugin_kit`. Run `flutter test` for `glacier`, `uplink_icons`, `uplink_routes`, `uplink_notes`, and `uplink_voice`. Voice also requires Homebrew `ffmpeg` and `ffprobe` for its MP4 tests. |
| **Native P2P** (`p2p`) | `ubuntu-24.04`, Rust `1.94.1` | `native/p2p/`, `packages/uplink_crypto/test/vectors/`, `apps/uplink/test/vectors/`, `.github/workflows/p2p-core.yml` | `cargo test --release --locked` and `cargo build --release --locked`. |
| **Summary gate** (`PR CI Gate`) | `ubuntu-24.04` | Always (`if: always()`) | Fails if `changes` failed or any executed job ended in `failure` or `cancelled`. Use `PR CI Gate` as the single required branch-protection check. |

## Relay release workflow (`.github/workflows/relay.yml`)

`relay.yml` runs on pushes to `main` touching `services/relay/**` or `.github/workflows/relay.yml` (and via `workflow_dispatch`).
Relay tags and archives use the version in `apps/uplink/pubspec.yaml` without its build number. Include `[relay checks only]` in the merge commit message to verify changes without publishing.
Linux x64 and arm64 programs compile on native runners while `check` runs analysis, the full UTC suite and the
Europe/Rome regression tests. The release and container jobs both wait for all checks and both native smoke tests.
Each job verifies the program archive before using it. The container uses the same executable as the download.
If the version already has a relay tag at another commit, a push runs the builds and checks without replacing
the published downloads or container images. Manual dispatch still runs the full publication workflow.

## Releasing Uplink

Merge the release PR on UplinkMessenger/Uplink and use a clean checkout of that exact commit.
Run `node tool/publish-source.mjs` to verify it against GitHub. This command is read-only.
Releases no longer replace main with a snapshot from another checkout. The release record, desktop
workflows and GitHub tag use the verified public commit.

- `node tool/release/release-all.mjs --status` reads live versions and reports saved desktop runs that finished ahead of their feeds.
- `node tool/release/release-all.mjs` verifies the source on each run, starts the independent platform scripts, and updates one GitHub
  draft as results arrive. Repeat the command from the same checkout to resume. Preserve `build/releases/<version>.json`
  across cleanups. It records the source commits, CI runs, step timestamps, feed hashes and build numbers.
- When an upgrade needs compatible relays first, start with `node tool/release/release-all.mjs --relay-first`. This rolls the
  regions, then Seattle, before shipping any clients. For changes with other compatibility requirements, deploy the
  services separately in the required order. An app release otherwise leaves running relays alone.
- For a replacement CI run, supply `--windows-run <id>` or `--linux-run <id>`. The selected workflow and commit must
  match the release. A failed upload can be retried with the saved run. Standalone desktop scripts still take
  `--on glyph --run <id>`. Use a recent GitHub CLI that prints the dispatched run URL.
- On main, each unsigned Rust library is cached under its locked source, compiler, flags, workflow and runner image.
  Use `--rebuild-native` on a fresh build to bypass both cache reads and writes. An existing run already has its artifacts.
  Keep the install and signing checks. Observe cold and warm timings on the same runner image.

The browser build verifies cached Brotli and gzip data against the original bytes before reusing it. Delete
`build/web-compression/` to reclaim space. `node tool/release/deploy-site.mjs --app build/web-app --app-only` updates just
the client. Omit `--app-only` to regenerate and deploy the site too, including feed data and the private overlay.
The server needs rsync, Python 3 and flock. Each deploy uses an empty stage, copies unchanged files from the live
tree, verifies the SHA-256 manifest, and carries over admin unless a new admin build was requested. A file that is
the live one byte for byte keeps that one's time, so a browser that has it is answered 304. `--full`
transfers all files with the same checks. Once all feeds agree, the coordinator runs
`node tool/release/release-site-versions.mjs` to refresh the static home and download labels without republishing site content.
Use `--dry-run` on that command to check what needs updating.

## Updating running relays

`node tool/release/deploy-relays.mjs` checks the regional inventory in `~/.config/uplink/relays.tsv` (code, city and IP in
the first three columns), using the existing `relays_ed25519` key and known hosts. Add `--primary` to check only
Seattle through the usual box login. Both commands are read-only by default.

Add `--deploy` to update binaries on provisioned hosts. The tool records each architecture's binary hash under
`build/relay/`, transfers gzip data in parallel, verifies and smoke-tests every staged file, then activates one
canary. Select a region with `--canary ewr`. Remaining regions restart in batches of two (`--batch 1` through
`--batch 3`). It checks service health and waits for mesh recovery between batches. A failing activation restores
the previous executable and stops the rollout. Healthy unchanged nodes stay connected unless `--restart` is set.
For provisioning or changing the primary's configuration, use `node tool/release/deploy-relay.mjs --gzip` and its existing
`--env` option. A restart disconnects active clients.

Run `node --test tool/ci/release*.test.mjs tool/ci/site_delta.test.mjs tool/ci/web_early.test.mjs` to exercise the local release checks.

## Validating workflow changes locally

Before merging workflow edits, verify syntax, shell scripts, and SHA pins locally:

```sh
actionlint -shellcheck=shellcheck .github/workflows/*.yml
```

To verify or update an action's commit SHA from its upstream tag (dereferencing annotated tags to commit objects):

```sh
git ls-remote --tags https://github.com/<owner>/<repo>.git "refs/tags/<tag>" "refs/tags/<tag>^{}"
```

## Companion project graphics

[Project README graphics](../.github/workflows/project-status.yml) runs twice an hour and on manual dispatch from main. The catalog in [projects.mjs](../apps/website/public/tests/projects.mjs) lists the public projects, workflows, docs and Orbit artwork. The publisher reads each workflow’s latest completed push on main and the corresponding jobs through the GitHub API. It never fetches project code, logs or artifacts.

A step count excludes runner setup, post steps and successful unnamed actions. The badge color follows the full workflow conclusion. Each SVG identifies the run date and commit. If a fetch fails the publisher keeps the previous dated result, updates other projects and reports the error. Unchanged results produce no commit.

The [results page](https://uplinkmessenger.com/tests/?repo=sdk) reads the generated JSON and draws the SVG with the same renderer. GitHub displays that SVG from the separate `project-status` branch. Scheduling and image caches can delay updates.

- Preview locally with `node tool/ci/project_status.mjs build/project-status`. Use `GH_TOKEN` for higher API limits.
- To change artwork, follow the [link artwork setup](../apps/website/src/share/README.md), install `cwebp`, then run `node apps/website/src/share/projects.mjs sdk`. Omit the repository name to redraw every background.
- Deploy changed website files under `apps/website/public/tests/` and run the workflow on main to republish the repository graphics.

## Reviewing new Dart processing

On pull requests, App analyze compares the merge result with its first parent. The advisory step annotates up to 12 added lines in the Flutter client's library. It looks for worker dispatch, whole-file synchronous reads, image conversion, and selected operations inside loops or render methods. It skips generated suffixes, web implementations and stubs. These syntax hints do not measure cost or block merging.

Check how often the call runs and how large its inputs get. First eliminate repeated work. For expensive batches, compare the existing Dart path with a shared native implementation including copies, setup and peak memory. Keep small work in Dart when it wins. Keep platform codecs and model providers where they already perform well.

To reproduce locally from `apps/uplink` with Flutter's Dart SDK, resolve the tools in `tool/ci/quality` with `dart pub get --enforce-lockfile`, then run `dart tool/ci/quality/dart_processing.dart BASE_COMMIT` from the app directory. The comparison ends at committed HEAD.
