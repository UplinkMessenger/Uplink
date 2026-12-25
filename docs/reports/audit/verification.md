# Implementation and verification

The [technical audit](findings.md) describes the original findings on [Uplink 0.13.70](https://github.com/UplinkMessenger/Uplink/commit/3923f5cddb4dc08772a76c42c036aa1f49cba595). The changes were first tested against that baseline, then integrated with [Uplink 0.13.71](https://github.com/UplinkMessenger/Uplink/commit/7903c314fe781d0479d94ac836d9a9f05bd65da9). The results below distinguish the two rounds.

**Release checks still open.** Run the Admin and Notes visual comparisons on the reference macOS runner. Test the native credential stores on their respective operating systems. Before deploying Stardust, back up the entire storage directory consistently and include the new files in restore procedures. Older releases read only the original file and may miss separately stored data.

## What changed

| Finding | Implementation |
| --- | --- |
| 1. Relay apps | The window and service resolve the same local crypto package. The service forwards and persists the optional `keeper` field. [Build instructions](https://github.com/UplinkMessenger/relay-app/blob/main/README.md) and lockfiles match the release toolchain. |
| 2. Pairing | [DeskStore](../../../lib/desktop/store.dart) orders saves, loads and deletes, including credential-store operations. [PhoneLink](../../../lib/desktop/link/link.dart) ignores obsolete callbacks and waits for local deletion before reporting success. An in-progress relay connection can finish the channel deletion. |
| 3. Sensitive logs | The [headless CLI](https://github.com/UplinkMessenger/relay-app/blob/main/headless/lib/cli.dart) shows pairing material only on explicit `pair` requests. Payment reconciliation records go to a private journal. To handle loss of the primary disk, configure [GHOST_STARDUST_HOLD_RECOVERY_DIR](https://github.com/UplinkMessenger/relay/blob/main/deploy/relay.env.example) on a separate volume. Monitor `hold.recoveryFailed` and `hold.recoveryFailures`. |
| 4. Failed writes | [KeptLog](https://github.com/UplinkMessenger/relay/blob/main/lib/kept_log.dart) preserves pending updates, backs off after failures and requests a complete snapshot when the queue reaches its limit. The relay waits for pending writes during shutdown. |
| 5. Desktop cache | [DeskCache](../../../lib/desktop/cache.dart) combines consecutive pending saves and moves serialization, encryption and file I/O to an isolate. Structural comparison replaces complete JSON encodings of phone responses. |
| 6. Payment history | [Stardust](https://github.com/UplinkMessenger/relay/blob/main/lib/stardust_hold.dart) separates prices, receipts and active payments. The same snapshot stores the payment and its pending receipt. After a restart, the outbox publishes missing receipts without duplicating existing ones. See the [operator guide](../../payments/tips-and-pay-to-dm.md). |
| 7. Dates | [Handles](https://github.com/UplinkMessenger/relay/blob/main/lib/handles.dart) interprets calendar dates at midnight UTC. |
| 8. Android MMS | [Store](../../../android/app/src/main/kotlin/com/infamousvague/ghostmessaging/Store.kt) resolves senders for incoming MMS messages on the final page. It batches lookups and falls back to individual queries. Provider tests count requests. Device latency remains unmeasured. |
| 9. Private files | Desktop, Admin and the headless service share private file handling. The [standalone relay](https://github.com/UplinkMessenger/relay/blob/main/lib/private_file.dart) retains an independent Dart implementation. Linux tests checked actual file modes. Simulations covered other access models. |
| 10. CI permissions | [Root workflows](../../../.github/workflows) grant publishing permissions per job, disable persisted checkout credentials and pin external actions to full commit SHAs. |
| 11. Verification | [PR checks](../../development/ci.md) select affected projects and local dependencies. Admin validates its manifest as YAML. Admin and Notes reference tests run on macOS. Changes also address asynchronous warnings in account recovery, helper storage and HTTP responses. |
| 12. Responsibilities | [HangoutRoom](../../../lib/voice/hangout.dart) delegates the send queue, voting and moderation. [RoomConnections](https://github.com/UplinkMessenger/relay/blob/main/lib/fed_rooms.dart) manages room connections independently of federation routing. |

## Performance measurements

Both sides of the comparison used Dart 3.13.5 AOT on Linux x64. These are **medians of three runs** per statistic, in milliseconds. The second run reversed the execution order. The inputs were synthetic, temporary storage was memory-backed and other processes shared the machine. The original audit used a different SDK and load. Compare columns within the tables below.

### Encrypted desktop cache

| Messages | Return to caller p50 | Return to caller p95 | Full write p50 | Full read p50 |
| ---: | ---: | ---: | ---: | ---: |
| 50 | 1.858 → 0.002 | 2.686 → 0.008 | 2.373 → 1.800 | 1.767 → 1.465 |
| 300 | 10.813 → 0.005 | 14.844 → 0.008 | 11.216 → 14.584 | 9.023 → 9.654 |
| 1,000 | 34.238 → 0.005 | 44.395 → 0.009 | 36.180 → 37.056 | 27.053 → 28.391 |
| 3,000 | 119.910 → 0.007 | 165.505 → 0.010 | 120.682 → 117.258 | 93.006 → 90.112 |

Each size used five warm-ups and 30 samples. Each message had a 180-character ASCII body. The first interval ends when `saveMessages` returns the future. Deferred work includes a microtask and copying data to the isolate, so this interval excludes some caller work. The full write waits for completion. Each sample reloads the messages and checks the count.

At 1,000 messages the caller regained control sooner, but the complete write took about 2.4% longer. The 300-message case also shows higher write latency. These measurements do not establish a frame-rate improvement. The cache retains the existing encrypted format.

### Stardust

| Receipts | Price update p50 | Lookup by ID p50 |
| ---: | ---: | ---: |
| 100 | 0.246 → 0.065 | 0.004 → 0.002 |
| 1,000 | 2.630 → 0.062 | 0.076 → 0.002 |
| 10,000 | 25.534 → 0.049 | 0.789 → 0.001 |
| 50,000 | 114.585 → 0.031 | 3.168 → 0.001 |

Each size used five warm-ups and 15 samples. Each sample changed the price and looked up the last receipt. Separate price storage and an in-memory receipt index remove the cost of rewriting or scanning historical receipts for those operations. These figures exclude blockchain calls and do not predict production disk latency.

## Regression checks

- **Desktop unpairing.** With Keychain disabled and a concurrent save, a fresh store recovered the removed pairing in 20 of 20 trials before the fix and zero of 20 afterward. A further group of 35 tests included this local probe. The previously intermittent unpairing case also passed three isolated reruns.
- **Relay metadata.** After a simulated write failure the journal remained dirty. Once storage recovered, both updates were present.
- **Receipt expiry.** The count of expired receipts stayed at zero after both cleanup and reload.
- **Graphics.** Six Admin and 89 Notes reference checks failed on Linux. Notes had the same failure count as the original run, with different individual cases. A malformed UTF-16 case was fixed and two formatting assertions now run separately. The 89 failures comprise 22 image comparisons, 54 pixel checks and 13 geometry checks. Text rendering differences may explain some failures. No reference images were regenerated. Use the [reference environment](https://github.com/UplinkMessenger/notes/blob/main/test/editor/reference_environment.json) to distinguish platform differences from regressions.

## Local verification before integration with 0.13.71

Tests used Flutter 3.47.6 with Dart 3.13.5 for the client and independent apps, Dart 3.11.6 for the relay, and Rust 1.94.1 for P2P. The client runs were targeted and overlapping. Their pass counts should not be added.

| Scope | Results |
| --- | --- |
| Client | 432 passed and one skipped in the last 49-file selection. A supplementary group passed 98 tests. Both targeted recovery cases passed. Analysis of `lib` and `test` went from 16 warnings and 113 informational messages on the pinned SDK to zero warnings and 112 informational messages. |
| Relay | 1,119 tests passed in UTC. Eleven date and account-lock cases passed again in Europe/Rome. Analysis, AOT compilation and CLI help succeeded. |
| Android | 170 JVM tests passed and one was skipped, including all five MMS sender cases among the passes. Gradle 9.5.0 reported API deprecations ahead of Gradle 10. |
| Native P2P | 103 release tests passed and eight were ignored. Three port and early-data cases passed together in 20 repeated runs. Machines without IPv6 loopback provide weaker test isolation. Rebinding an ephemeral port can still race another local process. |
| Relay apps | Six window tests and 22 service tests passed. The headless service built with `dart build cli` and its help command succeeded. |
| Admin and Notes | All 21 Admin functional tests passed. Notes had 1,182 behavioral passes and four skips. Its reference group had 106 passes, four skips and the 89 failures described above. |
| Other packages | Crypto 87, Plugin Kit 21 and Voice 17 passed. All 29 Routes tests passed in three consecutive runs. The isolated TCP reset test also passed ten times. |
| Linux x64 | Release builds succeeded for the main client, Admin and Relay. Only the WebRTC plugin's `unused-but-set-global` warning was exempted from `-Werror` on supporting compilers. It remains visible. After installing `patchelf` temporarily, the client and Admin bundles linked the video plugin against `libghost_mpv.so`. All three executables resolved their libraries with `ldd`. The GUIs were not launched. |
| CI and tooling | All eight root workflows passed actionlint with ShellCheck. All 13 external actions were pinned. No workflow granted global write permissions. The two modified Rust files passed rustfmt 1.100.0. Other VPN files had pre-existing formatting differences. The default Dart formatter differs from the [documented style](../../development/quality.md). |

The Admin lockfile classifies `yaml` as a direct development dependency without a version change. Strict resolution, analysis and 21 functional tests passed after regeneration. The documentation check initially covered 105 pages.

The review did not run the entire root Flutter suite, live relay tests, physical devices, signed releases or a deployment. Local validation did not cover native macOS Keychain or Windows ACL behavior. The checks below are local runs and are independent of GitHub-hosted CI.

## Integration with 0.13.71

- Refreshed the three app lockfiles for the upstream app version. All four Flutter projects passed strict dependency resolution. The headless service uses the Dart SDK bundled with Flutter for its build hooks.
- Repeated the complete relay suite on the new base. All 1,121 tests passed in UTC and all 11 date and lock tests passed in Europe/Rome. Static analysis, AOT compilation and the executable's help command passed.
- Enabled the new Glacier and Uplink Icons suites in the PR matrix. All 54 Glacier and 29 Icons tests passed. Glacier retains one informational diagnostic.
- Regenerated the English site from its sources, including two new SDK pages from the upstream release. The consistency check now covers 107 pages.
- Integrated the upstream Windows and Linux vault migration with the serialized pairing queue. Migration runs within the current load operation so it cannot wait on a new save queued behind itself. The [shared file writer](../../../lib/desktop/private_file_writer.dart) remains independent of Flutter. Tests cover overlap with unpairing, key deletion failures and vault unavailability. If a vault is unavailable, the file fallback still works, but removal of any previously stored vault item cannot be confirmed until the vault is accessible.
- The targeted client rerun covered 63 files with 544 passes and one skip. A focused group covering vault migration, storage, platform handling and source guards also passed all 72 cases. Client analysis on the clean upstream base reported 17 warnings and 113 informational messages. After integration there were no errors or warnings and 111 informational messages. The change to the live-test host list was checked statically only.
- All six Relay window tests, 22 service tests and 21 Admin functional tests passed. Each independent app passed static analysis. The headless CLI built successfully and its help command exited without creating files.
- Rebuilt the Linux x64 client in release mode. The video plugin links to `libghost_mpv.so`, and `ldd` found no missing dependencies. Clang still reports the WebRTC warning described above. CMake warns about a deprecated command in the third-party media plugin.

## Reproducing the regression checks

Use the [pinned SDKs and full CI commands](../../development/ci.md). Run each group from the repository root in a clean checkout. The first group exercises the storage and pairing paths. The second runs the complete server suite. The final group checks generated documentation and workflow syntax.

```sh
flutter pub get --enforce-lockfile
flutter analyze --no-pub --no-fatal-infos lib test
flutter test --no-pub test/desktop/desk_store_test.dart test/desktop/desk_cache_test.dart \
  test/desktop/desk_link_test.dart test/desktop/desk_vault_test.dart test/desktop/private_files_test.dart
```

With Dart 3.11.6 on the path, run the server checks in a subshell.

```sh
(
  cd services/relay || exit 1
  dart pub get --enforce-lockfile &&
  dart analyze lib bin test &&
  TZ=UTC dart test -j 2 --timeout 4x &&
  TZ=Europe/Rome dart test test/stardust_locks_test.dart test/handles_utc_date_test.dart
)
```

```sh
node tool/build-docs.mjs --check
actionlint -shellcheck=shellcheck .github/workflows/*.yml
git diff --check
```
