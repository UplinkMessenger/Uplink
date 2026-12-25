# Uplink 0.13.70 technical audit

14 December 2026 · [Baseline commit 3923f5cd](https://github.com/UplinkMessenger/Uplink/commit/3923f5cddb4dc08772a76c42c036aa1f49cba595) · Linux x64 · Flutter 3.50.0 · Dart 3.14.0

This report records the findings **before the changes**. See the [implementation and verification report](verification.md) for the fixes, repeat measurements and remaining release checks.

**Release priorities.** Fix dependency resolution before publishing either Relay app. Make desktop unpairing durable before the next desktop release. On the server, keep sensitive information out of logs and preserve pending changes when storage fails. The two measured performance problems can be addressed independently using synthetic data.

The review covered repository structure, selected source paths and callers, automated tests and five local probes. Index coverage was partial, particularly for Dart. The review included direct inspection of the gaps reported for the files in scope. It did not cover every line of the 6,379 tracked files. The initial investigation used isolated copies and published no results externally.

## Release priorities

### 1. Both Relay apps fail dependency resolution

The [main client](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/pubspec.yaml#L40) uses the local copy of `uplink_crypto`, while [uplink_routes](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/packages/uplink_routes/pubspec.yaml#L14) selects a Git dependency. The [desktop window](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/apps/relay/pubspec.yaml#L30) and [headless service](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/apps/relay/headless/pubspec.yaml#L20) override only Glacier. On a clean checkout, `flutter pub get` fails in both app directories. The independent Dart server in `relay/` resolves successfully.

Applying the same override as [Admin](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/apps/admin/pubspec.yaml#L24) exposes a second failure. [HeadlessRelay.setGrants](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/apps/relay/headless/lib/headless_relay.dart#L281) does not accept the optional [keeper parameter](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/lib/relay_host/manage.dart#L365) that the [request handler forwards](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/lib/relay_host/manage.dart#L432) and the [embedded implementation stores](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/lib/relay_host/relay_host_io.dart#L1288).

A trial patch aligned the sources, persisted the field when present and tested JSON with and without it. In an isolated checkout, 13 headless tests and six window tests passed. The patch also passed `git apply --check`. It excluded lockfile changes from the audit SDK. Regenerate the lockfiles with the release SDK, check the distributed packages and add a CI matrix that resolves, analyzes and tests each app from its own directory.

### 2. A pending save can restore a removed desktop pairing

[DeskStore](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/lib/desktop/store.dart#L44) queues writes, but [clear](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/lib/desktop/store.dart#L127) removes files and keys outside that queue. [PhoneLink](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/lib/desktop/link/link.dart#L410) starts some saves without awaiting them, including [mode changes](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/lib/desktop/link/link.dart#L474). [Unpairing](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/lib/desktop/link/link.dart#L587) waits only for deletion. With Keychain disabled, a fresh store read the pairing back in **20 of 20 trials** after both operations had completed. The probe deliberately overlapped the operations. It does not estimate how often this happens in use or establish that a phone accepts a subsequent connection.

Serialize saves and deletion through completion, including key storage. Invalidate older writes and surface deletion failures. Test restart, slow saves, new pairings and both working and unavailable key storage. After successful unpairing, loading the pairing must return `null`.

### 3. Sensitive data reaches ordinary logs

- On first start without managers, the [headless service](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/apps/relay/headless/bin/uplink_relay.dart#L94) prints a [pairing code, link and QR code](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/apps/relay/headless/bin/uplink_relay.dart#L122). The single-use code [expires after 30 minutes](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/lib/relay_host/manage.dart#L207). Exposure depends on access to the journal and its downstream copies. Log only a setup notice and show pairing material on explicit request in an authorized local terminal.
- When persistence fails, [StardustHold](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/relay/lib/stardust_hold.dart#L219) sends a full recovery record to standard error. It may contain identifiers, addresses, amounts and paid first-message metadata. Tests using synthetic data exercised this path. The review found no plaintext chat content in those observations. Keep payment reconciliation records in private, durable storage and report recovery failures explicitly, including when the primary disk fills up.

Use sentinel values to check both output streams and preserve the operator recovery procedure. See [OWASP guidance on excluding sensitive data from logs](https://cheatsheetseries.owasp.org/cheatsheets/Logging_Cheat_Sheet.html#data-to-exclude).

### 4. A failed relay metadata write loses an update

[KeptLog.flush](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/relay/lib/kept_log.dart#L112) drains its queue and advances its counter before storage confirms success. On failure it prints the error and completes the future. [HomeBook.save](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/relay/lib/home_record.dart#L375) also clears its dirty flag early. The same journal implementation backs [hub-pass](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/relay/lib/hub.dart#L694) and [hub-v2](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/relay/lib/hub.dart#L946).

The probe made the storage directory temporarily unavailable. After the first error, `dirty` was false. Once storage returned, only the second change reached the file. The probe covered metadata. It did not test the offline message queue.

Keep the in-flight batch until the write succeeds. After a partial write, rebuild a canonical snapshot or reconcile the last valid line before retrying. Bound memory and retry frequency, expose degraded storage and drain the queue on shutdown. Verify that the newest change to a key wins after a restart.

## Measured costs and performance questions

### 5. Saving the desktop cache blocks the caller

[LinkCalls](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/lib/desktop/remote.dart#L199) can request just 40 recent messages, then [compare two complete JSON encodings](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/lib/desktop/remote.dart#L169) and save the updated list. [DeskCache](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/lib/desktop/cache.dart#L53) serializes and encrypts the full list before returning its future. Calling it with `unawaited` leaves that work on the caller. The comparison itself is outside these timings.

| Messages | JSON bytes | Time to return p50 | Time to return p95 | Full read p50 |
| ---: | ---: | ---: | ---: | ---: |
| 50 | 12,891 | 1.58 ms | 2.38 ms | 1.40 ms |
| 300 | 77,591 | 7.57 ms | 10.88 ms | 6.04 ms |
| 1,000 | 258,891 | 24.19 ms | 32.32 ms | 20.00 ms |
| 3,000 | 778,891 | 82.21 ms | 106.61 ms | 66.82 ms |

The ahead-of-time (AOT) benchmark used 180-character ASCII messages, five warm-ups and 30 samples per size. It measured the method and did not count dropped frames. At 60 Hz a frame lasts 16.7 ms. The [initial view](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/lib/desktop/remote.dart#L128) requests 120 items. The 1,000-message case represents a longer history.

Combine consecutive pending updates for the same thread before encryption. Evaluate a persistent isolate for JSON and encryption while preserving operation order and invalidation on unpair. Consider encrypted pages and comparison of the changed window if further work is needed. The proposed target on the same hardware is a caller p95 below 4 ms at 1,000 messages, with identical data after edits, deletions and reload.

### 6. Stardust rewrites the archive and can lose expiry changes

When enabled, [setPrice](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/relay/lib/stardust_hold.dart#L253) triggers a [synchronous rewrite](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/relay/lib/stardust_hold.dart#L207) of receipts, direct messages, payouts and prices. [tipsById](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/relay/lib/stardust_hold.dart#L407) scans the archive even for a single ID. The [payment loop](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/relay/lib/stardust_hold.dart#L460) also saves unchanged pending receipts.

| Synthetic receipts | Price change p50 | Single-ID lookup p50 |
| ---: | ---: | ---: |
| 100 | 0.31 ms | 0.006 ms |
| 1,000 | 1.93 ms | 0.036 ms |
| 10,000 | 29.28 ms | 0.86 ms |
| 50,000 | 103.75 ms | 3.40 ms |

The AOT benchmark used five warm-ups and 15 samples without blockchain calls. Production archive sizes are unknown. The [timer](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/relay/bin/relay.dart#L485) runs every ten seconds. These figures measure one price change, not the cost of each tick.

[Cleanup](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/relay/lib/stardust_hold.dart#L428) removes expired records in memory but may not save them when nothing else changes. A 366-day-old receipt disappeared after a tick and reappeared when the file was reloaded before the next tick. Persist expiry and filter expired records on load. Separate historical receipts from active payments, index by ID and write only on real state changes. Keep the signed transaction on disk before broadcast and test restarts between transitions.

### 7. Registration dates depend on the machine time zone

[sinceOf](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/relay/lib/handles.dart#L349) interprets a calendar date as local midnight. The [response](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/relay/lib/handles.dart#L863) converts it to UTC. The [test](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/relay/test/stardust_locks_test.dart#L54) returned 7 December instead of 8 December in `Europe/Rome`. It passed in UTC and `America/New_York`. [nameHeldSince](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/relay/lib/handles.dart#L2204) already reads the same field in UTC. Unify the parsing rules and check age thresholds across daylight saving changes. The observed failure concerns the returned date. The effect on each age rule needs separate verification.

### 8. Android MMS sender lookups need profiling

[Store.messages](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/android/app/src/main/kotlin/com/infamousvague/ghostmessaging/Store.kt#L715) reads parts in groups of 100. For each incoming MMS whose sender is absent from the cache, [mmsSender](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/android/app/src/main/kotlin/com/infamousvague/ghostmessaging/Store.kt#L824) still queries the provider, even for rows later removed when merging and trimming the SMS/MMS page. Measure cold and warm query counts and latency. Resolve senders after pagination and batch reads where supported, with a fallback for vendor-specific providers.

## Security and maintainability

### 9. Verify access before writing secrets

[PrivateFiles](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/lib/desktop/private_files.dart#L19) ignores the exit code of `chmod` and continues after exceptions. [DeskStore](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/lib/desktop/store.dart#L44) writes the temporary file before setting permissions. The app attempts to restrict access to the folder [at startup](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/lib/desktop/main.dart#L115) without checking the outcome. [Federation](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/relay/lib/federation.dart#L603) logs a warning and proceeds if it cannot set the requested permissions. The review found no evidence that another user accessed the files.

Use a shared writer that creates a restricted file, verifies effective access and replaces the target atomically. Preserve the last valid copy and report failures when protection cannot be guaranteed. Handle Windows access control lists (ACLs) separately from POSIX mode bits.

### 10. Separate build and publication privileges

The [relay workflow](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/.github/workflows/relay.yml#L38) grants content and package write access to verification jobs. Actions use mutable tags, including during [publication](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/.github/workflows/relay.yml#L176). Start with read-only permissions or no permissions and grant each publishing job only what it needs. Pin dependencies to lockfiles or verified commit SHAs as described in [GitHub's secure-use guidance](https://docs.github.com/en/actions/reference/security/secure-use). Retain [update signature checks](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/lib/desktop/updates.dart#L432) and [helper hash checks](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/lib/inbox/helper_store.dart#L153).

### 11. Make project checks reliable

- The [relay workflow](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/.github/workflows/relay.yml#L68) runs analysis and only the self-host test. The [P2P workflow](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/.github/workflows/p2p-core.yml#L14) is manual. A separate development repository also handles general tests and [quality reports](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/docs/development/quality.md#L1). Add PR checks for affected projects and their dependencies. Remote branch protection settings were outside the review.
- [Admin](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/apps/admin/test/pubspec_test.dart#L14) compares the Flutter manifest section as raw text. Its [manifest](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/apps/admin/pubspec.yaml#L96) lists a missing onboarding directory and omits [test_status.json](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/pubspec.yaml#L181). Validate assets, fonts and shaders as YAML with explicit exceptions or generate shared lists. The [Admin](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/apps/admin/pubspec.lock#L248) and [Relay](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/apps/relay/pubspec.lock#L209) lockfiles reference outdated local app versions.
- Separate behavioral tests from image comparisons. Record the Flutter version, OS, fonts and renderer alongside [Notes references](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/packages/uplink_notes/test/editor/view/reference_test.dart#L13). Investigate caret and selection differences separately. Preserve reference images during diagnosis.
- Investigate Rust tests for [port reuse](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/native/p2p/src/tests.rs#L963) and [early data](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/native/p2p/src/tests.rs#L1837) that failed in parallel and passed serially. The early-data requirement warrants release-mode verification. An intermittent failure alone does not demonstrate a protocol flaw. In the [relay responsiveness test](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/relay/test/audit_fix_D_test.dart#L195), test whether requests receive service between operations independently of a load-sensitive wall-clock threshold.

### 12. Narrow the responsibilities of the largest files

Of 868 tracked Dart files under `lib` and `services/relay/lib`, 32 exceeded 1,500 lines. They contained 74,168 of 315,080 lines, including comments. This count excludes paths containing `third_party`, `localizations`, `/test/` and generated `.g.dart` files. Size helped prioritize review areas. It does not measure defects.

- [HangoutRoom](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/lib/voice/hangout.dart#L61) owns the send queue, votes, moderation and room state. Extract [vote tallying and persistence](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/lib/voice/hangout.dart#L1367) first. Test duplication and reordering and preserve selective notifications.
- [Federation](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/relay/lib/federation.dart#L3045) handles inter-relay forwarding and room sessions. Separate room connection management from routing and start with disconnect and reconnect tests.
- Prioritize asynchronous warnings affecting [account recovery](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/lib/account/recovery.dart#L277) and I/O. For each case, determine which future errors the handler must catch and when the cleanup block must release state.

## Baseline checks

| Area | Local result before implementation |
| --- | --- |
| Flutter client | 253 targeted tests passed in two groups covering performance, cryptography, updates, desktop, hosting and rooms. Partial client coverage. |
| Dart server | Initial run had 1,061 passes and two failures. All 1,063 passed with UTC and concurrency set to three. The timing test also passed alone. |
| Relay apps | Dependency resolution initially failed. With the trial patch, six window tests and 13 service tests passed. |
| Admin | Six passed and seven failed. One failure involved the manifest and six involved rendering. |
| Flutter and Dart packages | Crypto 87, Plugin Kit 21, Routes 29 and Voice 17 passed. Notes had 1,163 passes, four skips and 89 editor failures, including 49 pixel-row comparisons in the table and view tests. |
| Extension | Type checking passed, along with 51 Vitest tests. |
| Rust P2P | Locked debug profile. Parallel execution had 101 passes, two failures and eight ignored tests. Serial execution had 103 passes and eight ignored tests. |
| Go | Tests passed for Discord, Google Messages, Instagram, LinkedIn, Matrix with goolm, Messenger, Slack, Twitter and WhatsApp. Shared-copy checks passed. Signal requires a separate native library and was excluded. |
| Stardust contracts | 192 Foundry tests passed, including invariants. |
| Dart analysis | Client and tests had 16 warnings and 115 informational diagnostics. The relay had 14 warnings. Neither analysis reported static errors. |

**Limits.** The [Flutter workflow](https://github.com/UplinkMessenger/Uplink/blob/3923f5cddb4dc08772a76c42c036aa1f49cba595/tool/ci/messaging-tests.yml#L112) specifies 3.47.6. Under the locally installed 3.50.0, strict root lockfile resolution required adding `listen` and updating `test_api`. The initial review resolved dependencies only in a temporary copy. Rendering and diagnostic counts may vary with the SDK. Signed builds, physical devices, live public relays and formal cryptographic verification were outside the review. Performance in production and on other hardware remains unmeasured.

## Repeating the checks

The original five probes were local scripts run in a disposable copy of the baseline. The desktop lifecycle probe intentionally failed on that revision. The other probes printed timing or state observations. The [verification report](verification.md) describes the benchmark inputs and gives commands for the regression tests committed with the fixes.
