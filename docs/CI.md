# Continuous Integration and Workflow Security

This document describes the repository's GitHub Actions workflows in [`.github/workflows/`](../.github/workflows), their
least-privilege security model, pinned toolchains, and PR verification gates.

For the separate code-quality, unit-coverage, and security-scanner reporting pipelines published from `InfamousVague/glyph`,
see [`docs/QUALITY.md`](QUALITY.md) and [`tool/ci/`](../tool/ci).

## Security model

Every workflow in `.github/workflows/` follows four baseline rules aligned with
[GitHub's secure-use guidance](https://docs.github.com/en/actions/reference/security/secure-use) and the `zizmor` checks
in `tool/ci/security.mjs`:

1. **Least-privilege permissions per job.** Workflows default to `permissions: {}` or `permissions: contents: read`.
   Write scopes are granted only to the specific publishing or signing job that requires them:

   | Workflow | Top-level | Jobs with elevated permissions |
   | --- | --- | --- |
   | `pr-ci.yml` | `contents: read` | None (strictly read-only; safe for fork PRs) |
   | `relay.yml` | `{}` | `release`: `contents: write`; `image`: `contents: read`, `packages: write`; `names`: `packages: write` (`check` and `program` get `contents: read` only) |
   | `admin.yml` | `{}` | `windows`: `contents: read`, `id-token: write` (`linux` gets `contents: read`; `try-linux` gets `{}`) |
   | `windows.yml` | `{}` | `installer`: `contents: read`, `id-token: write` |
   | `linux.yml` | `{}` | None (`package`: `contents: read`; `try`: `{}`) |
   | `p2p-core.yml` | `contents: read` | None |
   | `helpers-check.yml` | `contents: read` | None |
   | `windows-video-check.yml` | `contents: read` | None |

2. **Immutable SHA pinning.** Every `uses:` reference in `.github/workflows/` is pinned to a verified 40-character Git
   commit SHA (dereferenced from annotated tags via `git ls-remote --tags`), with the corresponding version tag noted in
   an inline comment.
3. **No persisted git credentials.** Every `actions/checkout` sets `persist-credentials: false` so `GITHUB_TOKEN` is not
   written into `.git/config`.
4. **No script template injection.** Untrusted inputs, outputs, and secrets are passed through `env:` variables rather
   than interpolated directly inside shell `run:` scripts.

Release signing and client verification checks remain unchanged: desktop update signature verification
(`lib/desktop/updates.dart`) and downloaded helper SHA-256 pin verification (`lib/inbox/helper_store.dart`,
`.github/workflows/helpers-check.yml`) continue to gate shipped binaries.

## Pinned SDKs and toolchains

PR and release workflows use the same pinned toolchains so PR checks match release builds:

| Stack | Pinned version | Used for |
| --- | --- | --- |
| Flutter (`stable`, includes Dart `3.13.5`) | `3.47.6` | Root app, `apps/admin`, `apps/relay`, `apps/relay/headless` (uses Flutter's bundled `dart`), and Flutter packages (`glacier`, `uplink_icons`, `uplink_routes`, `uplink_voice`, `uplink_notes`) |
| Dart | `3.11.6` | `relay` server and compatible pure-Dart packages (`uplink_crypto`, `uplink_plugin_kit`) |
| Rust (`native/p2p`) | `1.94.1` (`native/p2p/rust-toolchain.toml`) | `native/p2p` (`rustup toolchain install --no-self-update`) |

## Focused PR CI (`.github/workflows/pr-ci.yml`)

`pr-ci.yml` runs on every `pull_request` (and on demand via `workflow_dispatch` with `run_all: true`). A lightweight
`changes` job inspects the PR diff (`git diff --name-only HEAD^1 HEAD`) and selects only the affected projects plus
their local dependents, without relying on third-party filter actions.

Static analysis fails on errors and warnings while keeping info-level diagnostics non-fatal (`--no-fatal-infos` for
Flutter; default `--fatal-warnings` / `--no-fatal-infos` for Dart). Every project with a committed `pubspec.lock` resolves
with `--enforce-lockfile`, and every test suite runs in full on a compatible runner without name or file exclusions.

| Target | Runner / SDK | Triggered by | Checks run |
| --- | --- | --- | --- |
| **Root Flutter app** (`app-analyze`, `app-test`) | `ubuntu-24.04`, Flutter `3.47.6` | `lib/`, `test/`, `assets/`, `shaders/`, `web/`, platform dirs, `tool/`, `relay/`, `packages/`, root `pubspec.*`, `analysis_options.yaml` | `flutter pub get --enforce-lockfile`, `flutter analyze --no-pub --no-fatal-infos lib test`, and 4 parallel shards running every non-live `test/**/*_test.dart` (`TZ=UTC`; root `test/flutter_test_config.dart` enables `OffTheMac` on Linux). |
| **Relay server** (`relay`) | `ubuntu-24.04`, Dart `3.11.6` | `relay/`, `.github/workflows/relay.yml` | `dart pub get --enforce-lockfile`, `dart analyze lib bin test`, full `TZ=UTC dart test -j 2 --timeout 4x`, `TZ=Europe/Rome dart test test/stardust_locks_test.dart test/handles_utc_date_test.dart`, and `dart compile exe bin/relay.dart` + `timeout 10 ... --help` smoke check in a temp dir. |
| **Admin app** (`apps/admin`) | `macos-26`, Flutter `3.47.6` | `apps/admin/`, `assets/`, `shaders/`, `web/`, `.github/workflows/admin.yml`, shared app deps | `flutter pub get --enforce-lockfile`, `flutter analyze --no-pub --no-fatal-infos`, and full `flutter test --no-pub` (including macOS golden screenshots). |
| **Relay window app** (`apps/relay`) | `ubuntu-24.04`, Flutter `3.47.6` | `apps/relay/`, shared app deps | `flutter pub get --enforce-lockfile`, `flutter analyze --no-pub --no-fatal-infos`, and full `flutter test --no-pub`. |
| **Relay headless app** (`apps/relay/headless`) | `ubuntu-24.04`, Flutter `3.47.6` (bundled Dart) | `apps/relay/headless/`, shared app deps | `flutter pub get --enforce-lockfile`, `dart analyze`, `dart test`, and `dart build cli -t bin/uplink_relay.dart` + `timeout 10 ... help` smoke check. Uses Flutter's bundled Dart (`3.13+` for `qr ^4.0.1` and transitive Flutter plugin resolution) and `dart build cli` (required for transitive build hooks in `llamadart` and `objective_c`). |
| **Packages** (`packages/*`) | `ubuntu-24.04` or `macos-26` for `uplink_notes` and `uplink_voice` | Own folder or local upstream package | Analyze all packages. Run `dart test` on Dart 3.11.6 for `uplink_crypto` and `uplink_plugin_kit`. Run `flutter test` for `glacier`, `uplink_icons`, `uplink_routes`, `uplink_notes`, and `uplink_voice`. Voice also requires Homebrew `ffmpeg` and `ffprobe` for its MP4 tests. |
| **Native P2P** (`p2p`) | `ubuntu-24.04`, Rust `1.94.1` | `native/p2p/`, `packages/uplink_crypto/test/vectors/`, `test/vectors/`, `.github/workflows/p2p-core.yml` | `cargo test --release --locked` and `cargo build --release --locked`. |
| **Summary gate** (`PR CI Gate`) | `ubuntu-24.04` | Always (`if: always()`) | Fails if `changes` failed or any executed job ended in `failure` or `cancelled`. Use `PR CI Gate` as the single required branch-protection check. |

## Relay release workflow (`.github/workflows/relay.yml`)

`relay.yml` runs on pushes to `main` touching `relay/**` or `.github/workflows/relay.yml` (and via `workflow_dispatch`).
Before building Linux `x64`/`arm64` binaries or pushing multi-arch container images to `ghcr.io/<owner>/ghost-relay`, its
`check` job runs `dart pub get --enforce-lockfile`, `dart analyze lib bin test` (warnings fatal, infos non-fatal), the
full `TZ=UTC` relay test suite (including `self_host_test.dart`), and the `TZ=Europe/Rome` timezone regression checks
(`stardust_locks_test.dart` and `handles_utc_date_test.dart`).

## Validating workflow changes locally

Before merging workflow edits, verify syntax, shell scripts, and SHA pins locally:

```sh
actionlint -shellcheck=shellcheck .github/workflows/*.yml
```

To verify or update an action's commit SHA from its upstream tag (dereferencing annotated tags to commit objects):

```sh
git ls-remote --tags https://github.com/<owner>/<repo>.git "refs/tags/<tag>" "refs/tags/<tag>^{}"
```
