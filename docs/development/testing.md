# Testing Uplink

Use the Flutter SDK pinned by the [PR workflow](../../.github/workflows/pr-ci.yml) and its bundled Dart SDK.
Run the commands below at the repository root. **make examples** fetches the plugin examples some tests read. **make website** clones the website's own repository, which the tests in `test/site` read. They are skipped without it. Keep local reports under `build/qa/` so a partial run cannot replace the results bundled with the app.

## What counts as evidence

| Check | What a pass establishes | What still needs separate evidence |
|---|---|---|
| [Render inventory](../../tool/ci/quality/ui_coverage.dart) | At least one measured line executed in each reported method marked as hit | Other branches, visual quality, interactions, platform-only code |
| [Screen tests](../../test/release_ui_test.dart) | Mounted controls and sections on a compact light RTL phone and a dark LTR desktop | Every combination of language, theme, account state, text scale and device |
| [Component interactions](../../test/component_interactions_test.dart) | Mixer input and disposal, sync overlay updates, Marketplace retry and length limits, shortcode selection, swatches, subtitles and release notes | Full screens, hardware and network behavior |
| [Media and spaces](../../test/voice/media_surfaces_test.dart) | Startup errors, space type changes, removing attachments in RTL and copying a saved transcript | Real media capture, speech recognition and OS permission dialogs |
| [Inbox connections](../../test/inbox/inbox_connection_ui_test.dart) | Teams and Google Chat cancellation, Mastodon fields, Signal code replacement and per-chat filter selection with local adapters | Real third-party authentication and account synchronization |
| [Friend journeys](../../test/friends/relay_journey_test.dart) | A sender finds a remote username and requests friendship. The receiver accepts or declines. Both stores and the UI agree | Friends on real servers need the live tests below |
| [Release timings](../../tool/perf/compare.dart) | Repeated Flutter test mounts on a comparable host stay inside measured tolerances | Hardware frame deadlines, startup, battery, memory and real user latency |
| [Live tests](../../test/live/README.md) | Disposable clients complete the named operations over real routes | Physical phones, carrier SMS, third-party accounts, push delivery and paid actions |

A test count alone gives no coverage percentage.

## Offline UI and component coverage

```sh
flutter pub get
mkdir -p build/qa
(cd tool/ci/quality && dart pub get --enforce-lockfile)
dart tool/ci/quality/ui_coverage_test.dart
dart tool/ci/quality/ui_coverage.dart --inventory build/qa/inventory.json
flutter test --no-pub -j 1 test/component_interactions_test.dart test/voice/media_surfaces_test.dart \
  test/inbox/inbox_connection_ui_test.dart test/friends/relay_journey_test.dart test/release_ui_test.dart \
  test/tool/release_perf_compare_test.dart test/tool/live_e2e_ci_test.dart
dart tool/ci/browser_tests.dart build/qa/browser.jsonl
```

The VM silently omits browser-only files. The [offline browser runner](../../tool/ci/browser_tests.dart) discovers those
files and launches muted Chrome. It runs the composer accessibility checks on both the VM and Chrome, checks the
browser map geometry, and tests Web Audio under both autoplay policies. A skipped case needs a real pass
under the other policy. Both raw logs sit beside the merged file. Browser tests contribute to the test results
separately from VM line coverage. Set `CHROME_EXECUTABLE` to use a specific Chrome or Chromium binary.

For a full measurement, collect all non-live files and include the otherwise unloaded libraries. Run in a clean checkout.
The generated import test goes in a temporary directory under `test/` so it uses the same test configuration.

```sh
set -eu
dart tool/ci/test_status.dart unit --out build/qa/unit.json --save build/qa/unit.jsonl --coverage build/qa/unit.info
generated=$(mktemp -d test/qa.XXXXXX)
trap 'rm -f "$generated/every_test.dart"; rmdir "$generated"' EXIT
dart tool/ci/coverage.dart every "$generated/every_test.dart"
flutter test --no-pub --coverage --coverage-path=build/qa/every.info "$generated/every_test.dart"
dart tool/ci/coverage.dart report build/qa/unit.info build/qa/every.info --out build/qa/coverage.json --summary build/qa/coverage.md
dart tool/ci/quality/ui_coverage.dart --strict build/qa/ui-coverage.json - build/qa/unit.info build/qa/every.info
```

Inspect `unit.json` for failures and skips even if report generation succeeds. The coverage tool reads Dart class methods such as
`build`, `paint`, `performLayout` and route builders in non-generated files under `lib/`. It reports UI file lines separately.
It distinguishes measured misses from absent line data. Where the VM only records a method entry, the report identifies
its line separately. Exports and static constants with no executable lines are marked as declarations only.
Inline callbacks share line numbers with surrounding code. Native
views, external packages, mixins, browser-only code and hand-written draw helpers need separate review.

Uplink CI uses `--strict` to require all inventoried render methods, executable UI file data and 100% of measured UI lines.
For a local check of render methods alone, use `--require-methods`.
For incremental checks, omit `--strict` and replace `-` with the previous full UI JSON. Previously reached methods
and newly added methods must be executed. An unresolved gap stays required on the following run.
A fresh baseline only records which methods were reached. Compare the same scope and platform each time.

The optional seek test needs FFmpeg and FFprobe on the path. A generated clip lets it run without any personal media.

```sh
ffmpeg -loglevel error -f lavfi -i testsrc2=duration=20:size=640x360:rate=24 \
  -c:v libx264 -threads 2 -preset veryfast -g 24 -b:v 1200k -pix_fmt yuv420p build/qa/stream-check.mkv
STREAM_FFMPEG="$PWD/build/qa/stream-check.mkv" flutter test --no-pub test/files/files_stream_ffmpeg_test.dart
```

## Reproduce the Mac CI coverage

Run these commands on macOS with submodules initialized. The preparation steps check the pinned
TDLib library and build the player frameworks. The second Flutter run enables launch diagnostics, the review build
and a dummy Discord client ID. The profile test uses a simulated approval and platform channel.

```sh
flutter pub get --enforce-lockfile
flutter test --no-pub tool/ci/prepare_tdlib_test.dart
bash tool/ci/prepare_mpv.sh
UPLINK_MPV_FRAMEWORKS="$PWD/build/qa/player/Frameworks" dart tool/ci/optional_tests.dart --mac-ci
```

CI requires both `build/qa/reports/mac.info` and `build/qa/reports/mac-launch.info` alongside the four VM reports.
Each run must finish with every expected suite present and no failed or skipped cases.

## Signal, WhatsApp and Matrix on Linux x86-64

After `make bootstrap`, use Node, Go 1.26 or later, rustup, a C/C++ toolchain, libclang, CMake,
zlib development headers and a recent protoc (CI uses 32.0). Run the following from the repository root.

```sh
sh tool/build/build-linux.sh --no-pub
flutter test --no-pub --dart-define-from-file=build/linux-helpers/defines.json test/inbox/helper_release_test.dart --plain-name 'Linux release'
```

The script builds the Linux release in `build/linux/x64/release/bundle`. For each of these three networks
without a published Linux pin, it puts the executable, licence and source reference in `data/helpers`
and compiles the expected size and SHA-256 into Uplink. Keep the bundle together. The test starts each
packaged helper with an empty profile and checks its signed-out status. Published helpers keep using
the normal verified download. Nothing is uploaded by these commands.

For `make dev`, build only the helpers you need with `sh tool/build/build-signalsidecar.sh linux`,
`sh tool/build/build-whatsappsidecar.sh linux` or `sh tool/build/build-matrixsidecar.sh linux`.
The development app finds them under `build/<name>-sidecar/linux/`.

## Run the native and helper checks without skips

On macOS, [the optional test runner](../../tool/ci/optional_tests.dart) checks all nine suites that depend on
native artifacts or services. It rejects missing suites, skipped cases, test failures and incomplete logs.
It enables the compiled Teams and Google Chat checks at compile time. Use a disposable checkout with
initialized submodules. The helper builder replaces its local staging directory. These commands do not
publish the helper or change its release pin.

Install the Flutter dependencies first. The native checks need a supported local GGUF file and a running
Ollama server with `qwen3.5:27b` already installed. The runner enables `UPLINK_TEST_OLLAMA_27B` for
a synthetic summary. Use `ollama list` to check available models. To use an isolated Ollama instance,
set `UPLINK_TEST_OLLAMA_PORT` to its loopback port before running the optional suite. Direct Flutter test
commands take the corresponding `--dart-define=UPLINK_TEST_OLLAMA_PORT=<port>`. The same installed 27B
model and summary assertions are required on either port. Release builds always use port 11434.

The TDLib build can be
replaced with a verified copy of the pinned Mac helper at `build/tdlib/mac/libtdjson.dylib`. Generate the
FFmpeg clip above. The commands below assume Go, Rust, Node and FFmpeg are available.

```sh
set -eu
: "${QWEN_GGUF:?Set QWEN_GGUF to the absolute path of a supported model}"
mkdir -p build/adapters build/qa
sh tool/build/build-tdlib.sh mac
sh tool/build/build-gmsidecar.sh mac
node tool/release/release-helpers.mjs --only gm --platform linux-x64 --again
for service in teams googlechat; do
  dart compile exe "tool/adapters/$service.dart" -o "build/adapters/$service-sidecar"
done
export CARGO_TARGET_DIR="$PWD/build/p2p-target"
cargo build --locked --manifest-path native/p2p/Cargo.toml
export GHOST_P2P_LIB="$CARGO_TARGET_DIR/debug/libghost_p2p.dylib"
export STREAM_FFMPEG="$PWD/build/qa/stream-check.mkv"
export QWEN_GGUF
dart tool/ci/optional_tests.dart --with-published-helpers
```

The final command reaches the public helper host and requests a synthetic, unpaired Google Messages session.
Leave the QR code unscanned. The test creates isolated data directories and does not need personal sign-in
credentials. The raw test results and coverage are in `build/qa/optional-native.jsonl` and
`build/qa/optional-native.info`. Override their directory with `UPLINK_QA_OUT`.
For a full run with the same dependencies, export `GHOST_GMSIDECAR_LIVE="$PWD/build/gmsidecar/mac/gmsidecar"`
along with `UPLINK_HELPERS_LIVE=1` and `GHOST_MLKEM_BENCH=1`. Pass `--dart-define=CHECK_ADAPTER_BINARIES=true` to Flutter.

## Release performance

```sh
UPLINK_BENCH_OUT="$PWD/build/qa/screen-times.json" flutter test --no-pub -j 1 test/release_ui_test.dart
dart tool/perf/compare.dart build/qa/screen-times.json
# With an accepted earlier run from the same machine and SDK
dart tool/perf/compare.dart build/qa/screen-times.json build/qa/previous-times.json
```

Use a quiet runner without coverage instrumentation. Each screen produces 15 measured mounts in microseconds.
The core layouts rotate through all screens for three warm-up circuits and 15 timed circuits.
Theme fixtures run in 15 passes, rotating the starting fixture each time. Each fixture has three warm-up
mounts on its first visit and one on later visits. Each visit contributes one timed mount so a short pause
is less likely to affect two samples for the same screen. Every timed sample counts. The timed interval
includes three pumped frames.
Assertions, fixture setup and cleanup occur outside it.
The compact RTL and desktop LTR runs cover contacts, add friend, compose, group and circle creation, 1,000 files,
emoji, chat, a call, Home with eight unread conversations and available settings. The benchmark also picks up every entry in the
[screen fixture list](../../test/themes_test.dart) in the light Ghost theme, including account recovery, scrolled
threads, translations, Files previews, plugin pages and circle management. Each of those mounts its own app shell
or page with a fresh navigator. Compare a case only with its own prior measurement.

The comparator fails if the median grows by more than 20% and 1 ms, or the nearest-rank p90
grows by more than 40% and 2 ms. Missing cases, malformed series and incompatible runner IDs also fail. An SDK or
runner change needs an explicitly reviewed new baseline. Hosted runners sharing an image can still differ in speed.

The publisher also compares **every passing unit and live test** with the previous passing result for the same file
and test name in the prior report. It highlights slowdowns above both 50% and 500 ms. Use this as a lead for profiling.
Timing includes setup and network delays. The release gate uses the repeated measurements above.
For native frames and retained objects see [the app driver](../../integration_test/perf_app_test.dart).
The files in [test/perf_live](../../test/perf_live) run live scenarios under the CPU and heap probe when explicitly enabled.

## One live run without retries

Use a fresh directory per attempt. The [qualification runner](../../tool/ci/live_once.dart) requires the native
library built above, an SDK checkout with its JS dependencies installed, and Chrome. It runs the 142 VM tests
serially, followed by ten Chrome calls with synthetic audio and video. The [case list](../../tool/ci/live_cases.json)
is an explicit allowlist. Update it deliberately when a case is renamed or added. Review new live writes before
changing the selection. In particular this run excludes the separate chain transaction and moderation report tests.

```sh
export UPLINK_SDK="$(cd ../sdk && pwd)"
unset UPLINK_LIVE_RELAYS UPLINK_TEST_HUB
UPLINK_LIVE=1 dart tool/ci/live_once.dart "build/qa/live-$(date -u +%Y%m%dT%H%M%SZ)"
```

Require a zero exit code and `clean: true` in `result.json`. Both machine logs are preserved. A failed setup,
teardown, skip, duplicate, missing case, incomplete stream or missing endpoint fails the run. The runner never
merges attempts. A reconnection or transfer resumption within a scenario is part of the feature being tested.
The Files quota counts creations until the UTC day changes. Deleting a test space does not restore that quota.

## Live A/B checks

```sh
UPLINK_LIVE=1 flutter test --no-pub -j 1 test/live/relays_live_test.dart test/live_relays_test.dart \
  test/live/relay_journey_live_test.dart test/live/files_fleet_live_test.dart
UPLINK_LIVE=1 bash tool/net/live_media.sh
```

For a small run use `UPLINK_LIVE_RELAYS=sea,ewr` on the paired suites and Chrome command.
The all-to-all circle always connects to every official relay. With 20 relays it checks 380 directed deliveries,
the exact sender and one stored copy per receiver, and a 10-second maximum. The mesh check requires each expected peer link.
When an endpoint fails to sign in, the circle test still collects delivery data for the connected clients if the
owner and a second client are available. The missing endpoint always fails the run.
Other paired tests match opposite halves of the official list, covering all endpoints in ten pairs. They do not exhaust
all possible pairings. A and B have distinct keys and connections inside the same process.

* The UI sends and accepts a friend request. Real stores exchange direct messages in both directions and confirm delivery.
  Calling uses the app's signalling and the recipient's decline button. This path skips media capture.
* Each direction uploads 8,193 random bytes once. The sender and receiver must both see the file in FilesStore
  within 30 seconds. The receiver searches Files, checks permissions and exact downloaded bytes, and observes
  deletion. The app shares the blob service across the fleet. If this fails, check the last step in the live report
  for the affected relay pair before repeating a network test.
* Chrome separately joins a private voice channel through two hubs. It uses synthetic devices and relay-only ICE.
  The test requires increasing inbound audio energy and decoded video frames on both connections, then remote mute,
  unmute and departure. Native microphone and speaker testing still requires the [device tests](../../integration_test).

Only disposable accounts and private spaces are used. Each username claim leaves a locked welcome entry on the main relay.
The clients request username release at teardown. The Files suite uses a single temporary space and checks the owner's
signed deletion response. Creation counts towards the service's daily limit even after deletion. To repeat a single
network check, use Flutter's `--plain-name` filter and avoid re-running the Files suite. The public share viewer's
byte comparison is independent of the functional tests and can run without creating a space. It accepts any version in
the website's history, because a change there is live only once the site is deployed. It needs `website/` with that history.

```sh
UPLINK_LIVE=1 flutter test --no-pub test/live/files_live_test.dart --plain-name 'public share viewer matches'
```

Running the broader live suite can also exercise testnet reads, Tor and SDK interoperability.

## CI

[Unit workflow](../../tool/ci/messaging-tests.yml) and [live workflow](../../tool/ci/messaging-e2e.yml) are source templates
for the separate glyph repository. A local change takes effect there only after the template is synced. A full live run uses
`dart tool/ci/live_e2e.dart --out build/qa/live --media`. Read `result.json`, `summary.md` and the raw logs. The wrapper
can exit successfully while reporting failures. VM failures get one retry and the original error remains visible.
Each selected pair suite must report passes covering every selected relay. Missing pairs, skips and truncated logs fail.
Selecting individual VM files in the workflow skips the separate Chrome stage.

The release job checks the offline browser log, all coverage shards, the import-only LCOV and an isolated benchmark artifact. The template also
fails on unresolved unit failures and a drop in overall line coverage of more than one percentage point.
It publishes `ui-coverage.json` and the last accepted `screen-times.json` beside `coverage.json` on the results branch.
The first comparable run establishes timing history. A regression leaves the last accepted times in place.
