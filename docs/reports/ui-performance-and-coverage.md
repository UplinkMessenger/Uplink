# Screen timings and UI coverage after the Rust migration

The [follow-up measurements](ui-performance-followup.md) trace the account pauses to retained test screens, revisit the four repeated slowdowns and compare the actual invite picker in both versions. The figures below record the earlier pass.

[Release CI for 0.17.0](https://github.com/UplinkMessenger/Uplink/actions/runs/52181863255) flagged 25 screens against 0.16.6. In the local comparison, 23 of those 25 had a lower median after the changes than in 0.17.0. Across all 124 common screens, 35 crossed the single-block median threshold on 0.17.0 and 16 did on the revised build, both relative to 0.16.6. The clearest gain was desktop Files with 1,000 items. It fell from 24.96 ms to 13.82 ms, close to 0.16.6 at 13.68 ms.

## How to read the measurements

The same Flutter 3.47.6 benchmark driver ran in separate checkouts of 0.16.6+346 (`b8ed1e536`), 0.17.0+347 (`fb1f688a0`, core `6f522ea`) and the changes based on `ab73df1c0` (core `bf93e2c`). Each checkout used its own fixtures and pinned dependencies. The table uses block 3 on all three, one process at a time on the same Mac, with VM service enabled and coverage off. Each entry comes from 15 warmed widget mounts. The median is the eighth sorted time and p90 is the fourteenth. Times include Flutter layout and painting during the fixture's first frames. Setup and teardown are outside the stopwatch.

These measurements describe repeated visits in a local Flutter test process. They cannot establish release frame times on physical phones, cold startup, network latency or the cost of opening a new file log. A screen with the same name can have different controls. In particular, the old circle invite was a simpler form. The new one includes a searchable friend and contact picker and the benchmark opens its QR code.

To reproduce a block, bootstrap each checkout separately and run from its app root with a distinct output path.

```sh
TZ=UTC UPLINK_LIVE=0 UPLINK_BENCH_BLOCK=3 UPLINK_BENCH_OUT="$PWD/build/screens-3.json" \
  flutter test --no-pub --enable-vmservice -j 1 -r expanded test/support/ci_benchmark.dart
```

## Where the time went

* Files used to build a full loading list while waiting for an already available log to be sorted. The revised page keeps the full placeholder for unread logs. Reopening the same local projection can reuse the last result. Live books and calendar queries bypass the cache. Rust skips case folding for empty searches and moves the folder list into the result.
* A lookup for a circle invite word spent about 4 ms in key derivation in a diagnostic trace. Rust now waits for an encrypted response before deriving the opening key. Missing or offline replies avoid that work. Opening the actual link still requires the same derivation.
* Settings reuses the order, grouping, model flags and display choices when the inputs match. Plugin factories and visibility checks are read live. Message classification reuses the dispatch plan and rechecks access. Single-line messages skip file-card parsing because file cards require a second line. The invite picker shows available friends immediately, and the QR painter draws adjacent dark modules in a single operation.
* CPU samples from chat fixtures showed that a phone thread could initialize the account and relay watchers from its first layout. A phone thread or list can now use the device core before those services start. The full app normally initializes those services already, so the difference in a running session may be smaller.
* Call pages follow the active room's roster and session instead of waking for every other room. The local call audit recorded zero call-page rebuilds for chat messages in either room. The issue had been intermittent in CI. The new regression test also verifies that a change in the active room still updates the page.

## Local measurements in milliseconds

The first 25 rows correspond to the release CI alerts. Additional rows include every other local alert and both new Work settings fixtures. A flag compares the revised build with 0.16.6 using the single-block thresholds in [compare.dart](../../tool/perf/compare.dart). Median requires both over 20% and over 1 ms slower. P90 requires both over 40% and over 2 ms slower. The CI decision uses multiple blocks, so a flag here is a reason to investigate. A dash in a timing column means the fixture did not exist.

| Screen | Median 0.16.6 | Median 0.17.0 | Median revised | p90 0.16.6 | p90 0.17.0 | p90 revised | Flag |
|---|---:|---:|---:|---:|---:|---:|---|
| desktop/files-1000 | 13.68 | 24.96 | 13.82 | 14.60 | 26.64 | 14.97 | — |
| desktop/settings/storage | 3.32 | 4.01 | 3.95 | 4.53 | 5.81 | 5.81 | — |
| desktop/settings/you | 6.41 | 7.63 | 7.42 | 7.39 | 8.62 | 7.99 | — |
| ghost-light/circle-dock | 30.49 | 40.40 | 36.85 | 34.66 | 42.78 | 42.61 | median |
| ghost-light/circle-invite | 4.56 | 12.52 | 8.48 | 6.27 | 13.59 | 9.77 | median, p90 |
| ghost-light/circle-invite-banner | 26.76 | 36.33 | 32.35 | 28.25 | 38.36 | 47.44 | median, p90 |
| ghost-light/circle-invites-tab | 25.52 | 34.12 | 31.22 | 28.05 | 45.55 | 39.75 | median, p90 |
| ghost-light/circles-tab | 23.02 | 32.08 | 29.81 | 27.19 | 33.92 | 33.79 | median |
| ghost-light/conversations | 24.20 | 34.40 | 30.64 | 29.83 | 37.64 | 33.43 | median |
| ghost-light/conversations-narrow | 24.89 | 33.22 | 29.13 | 29.14 | 35.53 | 32.99 | — |
| ghost-light/files | 10.83 | 21.34 | 11.53 | 11.72 | 24.63 | 13.29 | — |
| ghost-light/files-activity | 12.97 | 22.64 | 13.83 | 15.35 | 25.43 | 16.45 | — |
| ghost-light/files-activity-wide | 14.66 | 22.63 | 15.86 | 15.62 | 24.13 | 18.70 | — |
| ghost-light/files-empty | 4.45 | 13.27 | 4.90 | 6.15 | 14.57 | 6.23 | — |
| ghost-light/files-grid | 16.29 | 24.01 | 17.84 | 19.53 | 25.61 | 21.30 | — |
| ghost-light/files-grid-wide | 20.56 | 27.84 | 22.34 | 25.15 | 37.31 | 33.40 | — |
| ghost-light/files-share-in | 27.87 | 38.31 | 33.68 | 30.77 | 40.70 | 39.19 | median |
| ghost-light/files-uploading | 13.15 | 22.75 | 13.80 | 16.24 | 25.04 | 16.42 | — |
| ghost-light/files-wide | 12.44 | 21.46 | 13.40 | 14.18 | 22.94 | 18.70 | — |
| ghost-light/group-narrow | 16.80 | 20.52 | 20.68 | 20.52 | 22.32 | 22.42 | median |
| ghost-light/thread | 15.96 | 19.96 | 18.59 | 16.82 | 21.42 | 20.47 | — |
| ghost-light/thread-scrolled | 22.51 | 26.93 | 25.93 | 24.49 | 28.79 | 28.86 | — |
| ghost-light/thread-scrolled-360 | 20.60 | 26.95 | 26.28 | 22.67 | 28.31 | 29.60 | median |
| ghost-light/translated | 16.95 | 19.96 | 20.67 | 18.57 | 21.51 | 22.67 | median |
| phone-rtl/files-1000 | 9.95 | 24.61 | 10.89 | 12.08 | 29.74 | 14.02 | — |
| desktop/settings/devices | 5.12 | 5.64 | 5.21 | 6.35 | 6.96 | 8.91 | p90 |
| ghost-light/account-create | 4.81 | 5.57 | 5.87 | 7.13 | 6.63 | 7.03 | median |
| ghost-light/account-me | 10.47 | 10.76 | 11.82 | 11.06 | 12.77 | 447.03 | p90 |
| ghost-light/account-signin-waiting | 7.03 | 9.52 | 9.55 | 10.20 | 10.49 | 13.33 | median |
| ghost-light/circle-list | 6.69 | 7.95 | 7.78 | 8.36 | 8.88 | 11.79 | p90 |
| ghost-light/inbox | 10.47 | 12.20 | 13.04 | 11.57 | 15.49 | 17.96 | median, p90 |
| ghost-light/plugin-detail-spam | 49.15 | 52.46 | 53.87 | 56.38 | 65.82 | 388.05 | p90 |
| ghost-light/space-members | 2.82 | 3.08 | 3.88 | 3.82 | 4.58 | 5.20 | median |
| ghost-light/space-room | 12.10 | 14.98 | 15.70 | 12.88 | 16.52 | 17.68 | median |
| ghost-light/thread-narrow | 16.70 | 21.29 | 20.44 | 18.70 | 23.58 | 29.34 | median, p90 |
| desktop/settings/work-apps | — | 9.99 | 10.96 | — | 10.61 | 18.26 | — |
| phone-rtl/settings/work-apps | — | 10.16 | 10.64 | — | 10.85 | 16.81 | — |

## Repeatability

In a second order (block 1), 25 of the 25 release alerts had a lower median on the revised build than on 0.17.0. The two runs differ in order and machine load. Of the 124 shared screens, 4 crossed the median threshold relative to 0.16.6 in both orders. These are the clearest remaining leads for profiling on a real device.

* `ghost-light/circle-invite`
* `ghost-light/circle-invites-tab`
* `ghost-light/circles-tab`
* `ghost-light/space-room`

The following p90 results crossed the threshold relative to 0.17.0 in block 3. The second order shows how sensitive a p90 based on 15 samples can be to two long pauses. Both observations are kept.

| Screen | 0.17.0 block 3 | Revised block 3 | 0.17.0 block 1 | Revised block 1 |
|---|---:|---:|---:|---:|
| ghost-light/account-me | 12.77 | 447.03 | 16.17 | 635.10 |
| ghost-light/files-preview | 3.20 | 5.37 | 4.84 | 3.89 |
| ghost-light/plugin-detail-spam | 65.82 | 388.05 | 57.87 | 59.80 |

## Smaller repeat

The same driver ran again with only the ten named Ghost light screens selected using Flutter's test name filter. Each screen had 15 measurements on each version. The question was whether the slowest visits still occurred when the process ran fewer fixtures. These numbers are a diagnostic. They do not replace any of the complete runs.

| Screen | Median 0.16.6 | Median 0.17.0 | Median revised | p90 0.16.6 | p90 0.17.0 | p90 revised |
|---|---:|---:|---:|---:|---:|---:|
| ghost-light/account-me | 12.16 | 12.21 | 11.88 | 18.80 | 14.26 | 15.63 |
| ghost-light/circle-invite | 6.08 | 13.89 | 8.80 | 16.70 | 18.29 | 12.56 |
| ghost-light/circle-invites-tab | 32.39 | 39.28 | 34.17 | 53.85 | 51.16 | 50.53 |
| ghost-light/circles-tab | 26.89 | 34.88 | 30.01 | 96.02 | 41.11 | 44.53 |
| ghost-light/files-preview | 3.35 | 3.07 | 2.89 | 8.47 | 4.13 | 3.41 |
| ghost-light/group-narrow | 21.22 | 23.28 | 21.81 | 27.92 | 28.95 | 28.48 |
| ghost-light/plugin-detail-spam | 56.83 | 52.12 | 53.35 | 85.59 | 102.28 | 82.57 |
| ghost-light/space-room | 15.97 | 16.31 | 16.28 | 22.87 | 27.13 | 29.61 |
| ghost-light/thread | 20.24 | 22.52 | 21.18 | 34.84 | 25.11 | 27.01 |
| ghost-light/translated | 20.42 | 23.51 | 21.63 | 33.30 | 46.57 | 28.66 |

The account page's p90 was 15.63 ms here, compared with 447.03 and 635.10 ms in the two full runs of the revised build. The long pauses are unresolved. They did not reproduce in the shorter run. Measurements on an installed app with frame and memory traces would help distinguish a page-specific stall from one that builds up across mounts. The invite picker still took longer than the simpler 0.16.6 form even in the short run.

## Verification

The [baseline UI job](https://github.com/UplinkMessenger/Uplink/actions/runs/52190998027) at `ab73df1c0` missed 301 of 96,567 executable lines across 90 files and four of 1,504 render methods. Tests now exercise the missed paths, including failures, empty states and live interactions. Some duplicate or unreachable code no longer exists.

The local strict check reached **96,581 of 96,581 executable UI lines** and **1,504 of 1,504 render methods**. This is a combined result. A new inventory and targeted Flutter runs covered 64,769 UI lines locally. For the rest, the baseline LCOV reports were reused only on unchanged lines. Matching blocks from a line-by-line comparison remapped shifted line numbers in edited files. Added and changed lines received no previous hits. The repository's strict coverage checker ran without new exclusions or threshold changes. A fresh run of all CI shards is still needed for an independent result. Line coverage establishes execution and cannot certify every state or visual detail.

* The main group ran 1,959 tests across 115 files. Separate runs passed 24 call performance tests, 53 account and Vault tests and 19 Work, relay and desktop tests. A further 379 tests passed after the chat startup change. Some files appear in more than one run.
* Rust passed 3,240 library tests with six ignored. Formatting, Clippy, bindings regeneration and Dart analysis passed.
* The installed-app test used to count cold Dart pages, which the Rust store no longer exposes. Its replacement reopens the stored blocks, checks the unread count and eight-row tail, verifies that reading did not write blocks and checks all 500 messages are still available. Three core smoke tests passed on the Flutter host. The Android and Mac Direct tests passed analysis only.
* Work used synthetic credentials, a local relay and temporary vaults. Tests cover already connected accounts, concurrent updates and removals, retry after disconnection, stale records, invalid copies and a paired desktop's sign-out. Live provider logins and a physical handset paired to a desktop remain untested.
