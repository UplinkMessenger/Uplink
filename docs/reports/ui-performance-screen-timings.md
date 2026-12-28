# Screen performance after the Rust port

This pass starts at app `ecc9859427` and keeps core `bf93e2c`. It targets work shared by the slower screens in the [previous comparison](ui-performance-followup.md).

## Where the time went

- Reading a network's ID repeatedly fetched a large, immutable offer from the Dart binding. Account helpers now read their ID and helper name once. A network list checks the current availability, type and sign-in flags before reusing Rust's indices. The caller still gets a fresh list of the current objects.
- Settings and plugin cards ask Rust for the same decisions repeatedly. The app reuses answers by their inputs. Connection state, helper downloads, a different device policy, and changes made without notifications are checked on read. The switch cache has a per-app limit of 128 keys. Plugin placement keys hold only booleans.
- Concurrent settings replies share a notification and a snapshot of the facts shown. Delayed replies still update the page. Section order, translated labels and visibility can change independently.
- Conversation lists skip a disposable empty snapshot and unchanged badges. Threads reuse the current audience and each author's name, including invalidation on a change to a recipient in place. Loading rows in the inbox and Contacts omit focus and gesture controls. Placeholder contacts have no presence listeners.
- Local search watches attach to the same device core before the network services start. Attaching those services later preserves the search library. A translation store without enabled rules or prior work has nothing to start.
- Emoji cells no longer allocate keep-alive wrappers. The temporary grid drawn during loading has no actions. The loaded grid retains its keyboard handling, press animation, accessible labels and repaint boundaries.

### Warm operations

Median of 31 batches after five warmups in `flutter test --no-pub -j 1 test/ui/shared_rules_perf_test.dart`, without coverage. Both versions ran the same code in the test. The timing includes the Dart caller and any trips to Rust.

| Work per batch | Before | After |
|---|---:|---:|
| 1,000 switch reads | 445 µs | 69 µs |
| 1,000 network lookups | 6,119 µs | 44 µs |
| 200 network lists | 294 µs | 83 µs |
| 100 plugin cards, four placement decisions each | 3,211 µs | 112 µs |

These are repeated reads with stable inputs. Opening a page includes more work, especially Flutter layout and painting.

In a separate diagnostic run I counted calls into the native library in one timed round of the desktop fixtures and two rounds of the light-theme fixtures. Across those mounts there were 51,062 calls before and 38,909 after the shared changes, down 24%. Switch decisions fell from 6,424 to 962. Opening the Conversations fixture took 1,186 calls across its two visits before and 754 after. These counters ran before the final loading-row and empty-window adjustments and were removed for timing.

## Full screen timings

All 126 current fixtures ran three times, retaining 15 mounts per screen in each process after warmup. Each mount includes the first frame and two follow-up frames. This is CPU-side elapsed time in the Flutter widget tester on one Apple Silicon Mac, with a simulated clock, synthetic data and the test runner's inline calls to Rust. The measures do not include physical phone hardware, network delay or release GPU frame times.

I used the same three fixture orders as the saved measurements. The harness randomizes the light-theme screens after the first run. The desktop and right-to-left phone circuits rotate their starting point within each process. The baselines are the previous Rust build and 0.16.6 (`b8ed1e536`) with the [same missing-channel answers](ui-performance-followup.md). Those processes ran earlier, so load, compiler warmup and garbage collection can affect small differences. No samples were removed.

“Typical change” is the median of each fixture's percentage change in median time. A negative number means less time. Each fixture gets one vote, irrespective of how often people use it. “All three” counts fixtures with a lower median in every block. The settings rows are subsets of the layout rows.

### Compared with the previous Rust build

| Group | Screens | Lower median | All three | Typical change | Lower p90 |
|---|---:|---:|---:|---:|---:|
| All | 126 | 118 | 80 | −7.7% | 90 |
| Desktop | 23 | 23 | 19 | −16.7% | 21 |
| Desktop settings | 13 | 13 | 13 | −21.0% | 13 |
| Right-to-left phone | 23 | 16 | 1 | −1.0% | 2 |
| Right-to-left phone settings | 13 | 10 | 0 | −2.5% | 1 |
| Light theme | 80 | 79 | 60 | −7.3% | 67 |

### Compared with 0.16.6

I excluded the two Work apps fixtures that have no baseline and the circle-invite fixture that changed screens. The [previous same-picker comparison](ui-performance-followup.md) explains that difference. Counting all 124 matching names gives the same overall percentage change.

| Group | Screens | Lower median | All three | Typical change | Lower p90 |
|---|---:|---:|---:|---:|---:|
| All | 123 | 39 | 11 | +3.4% | 55 |
| Desktop | 22 | 8 | 5 | +1.4% | 10 |
| Desktop settings | 12 | 4 | 3 | +1.4% | 6 |
| Right-to-left phone | 22 | 5 | 1 | +5.5% | 2 |
| Right-to-left phone settings | 12 | 3 | 0 | +10.4% | 1 |
| Light theme | 79 | 26 | 5 | +3.3% | 43 |

Contacts beat both baselines on all three layouts. In the wider thread view after scrolling, the median is still 24.69 ms compared with 22.32 ms before the port. The group thread went from 15.12 ms in 0.16.6 to 18.17 ms in the previous build and 17.35 ms here. These results do not establish a faster app overall.

## Longer visits

The repository's three-block comparison (`dart tool/perf/compare.dart --blocks`) found no repeated median regression against the last Rust build. It flagged the slowest tenth of visits to desktop Compose and phone Security. Against 0.16.6 the same two tails, plus the Home and 1,000-file tails and the phone General median (`settings/about-app`), crossed the thresholds.

I recorded two additional runs with the VM's GC timeline enabled. One 27.3 ms Compose visit overlapped a 15.6 ms old-generation collection. The same screen never exceeded 7.5 ms in the other trace. Home had 46.0 and 48.7 ms visits overlapping 16.5 and 15.8 ms collections. On phone Security, two visits of 24.9 and 27.1 ms overlapped 11.4 and 8.6 ms collections. Its worst visit of 61.6 ms overlapped only 1.9 ms of collection. Garbage collection explains part of the variation. The remaining pause is unaccounted for. Timing alone does not identify a Rust stall.

### Alternating-version check

I repeated ten fixtures in the order 0.16.6, revised, revised, 0.16.6, rotating the starting page each round. Each process kept 45 visits per fixture, for 90 per version. These runs keep the normal controls and the same three frames. They change the surrounding workload by restricting each layout to five pages. All times are milliseconds.

| Screen | 0.16.6 median | Revised median | 0.16.6 p90 | Revised p90 | Pairs with lower median |
|---|---:|---:|---:|---:|---:|
| desktop/compose | 6.34 | 6.43 | 8.85 | 8.78 | 1 |
| desktop/contacts | 10.51 | 7.45 | 12.40 | 9.60 | 2 |
| desktop/home-8-unread | 19.23 | 19.75 | 24.35 | 23.98 | 0 |
| desktop/settings/about-app | 5.20 | 5.72 | 6.81 | 7.04 | 0 |
| desktop/settings/security | 10.61 | 11.52 | 15.04 | 15.37 | 0 |
| phone-rtl/circle | 18.02 | 18.09 | 26.55 | 27.82 | 0 |
| phone-rtl/contacts | 10.95 | 8.04 | 16.16 | 11.00 | 2 |
| phone-rtl/files-1000 | 9.83 | 9.92 | 14.34 | 14.57 | 0 |
| phone-rtl/settings/about-app | 5.40 | 5.64 | 7.41 | 8.38 | 1 |
| phone-rtl/settings/security | 11.76 | 12.01 | 15.85 | 15.95 | 1 |

The larger tail differences from the full circuits did not repeat here. Phone General was 0.24 ms slower by median, compared with 1.15 ms in the full run. The full-run alerts remain visible because these shorter circuits cannot rule out an interaction with another page.

## Native macOS frames

A temporary integration test mounted real widgets with a synthetic phone in separate local debug builds. Each build used an isolated profile, a loopback relay address and its own compiled dependencies. The test dismissed the splash, used the actual 1,382 × 923 logical window at 2× scale and checked the picker popover's height. It verified each screen by a page or control. The test matched each first frame to the engine timing by its frame number.

The order was 0.16.6, revised, revised, 0.16.6. Each process took nine samples per screen after two warmups. Times below are medians in milliseconds. “Wins” counts the two paired runs in which the revised build duration was lower. The Flutter runner reported that it could not bring the windows to the foreground. The engine did report timings at the actual window size. End-to-end input latency and displayed frame rate remain unmeasured.

| Screen | 0.16.6 build | Revised build | Change | Wins | 0.16.6 raster | Revised raster |
|---|---:|---:|---:|---:|---:|---:|
| contacts | 21.85 | 10.37 | -52.5% | 2 | 0.439 | 0.406 |
| add-friend | 5.16 | 3.85 | -25.5% | 2 | 0.315 | 0.298 |
| emoji | 43.42 | 29.08 | -33.0% | 2 | 0.654 | 0.717 |
| alerts | 10.86 | 9.43 | -13.2% | 1 | 0.375 | 0.352 |
| conversations | 15.16 | 11.42 | -24.7% | 2 | 0.478 | 0.416 |
| look | 17.00 | 12.33 | -27.5% | 2 | 0.639 | 0.544 |
| security | 10.61 | 8.86 | -16.5% | 2 | 0.426 | 0.388 |
| storage | 5.96 | 4.69 | -21.3% | 1 | 0.342 | 0.289 |
| voice | 25.33 | 17.18 | -32.2% | 2 | 0.572 | 0.469 |
| you | 7.43 | 6.29 | -15.3% | 2 | 0.512 | 0.458 |
| about-app | 9.64 | 6.50 | -32.6% | 2 | 0.397 | 0.358 |
| devices | 12.85 | 6.53 | -49.1% | 2 | 0.423 | 0.354 |

The median build time fell on 12 screens, including 10 in both pairs. Median rasterization took less than 1 ms on 12 of 12 screens in the revised build. Rasterization is only one stage of a frame. The build phase still took several milliseconds.

An initial diagnostic used the test viewport on the splash-sized window and returned essentially zero raster timings. It also gave the emoji picker a full window's constraints. I discarded that setup and rebuilt the 0.16.6 media dependencies independently before recording the two pairs above.

## Verification

- App analysis and separate analysis of `native/core/dart` passed. Rebuilding the translation catalog produced no tracked string changes.
- 1,629 tests in the affected suites passed. Another 45 screen, contact search and notes tests passed, including the extra paths identified by coverage. The three full timing runs passed their assertions. The timed runs did not collect coverage.
- The repository's strict UI check reached **96,669 of 96,669 measured UI lines** and **1,504 of 1,504 render methods**. It combined a fresh inventory of all 955 library files and current test coverage with prior CI and local hits carried forward only on unchanged source lines. The comparison matched identical line blocks across revisions in each edited file. No thresholds or exclusions changed. The full set of CI shards was not rerun.

## All measured screens

Times are milliseconds. “Previous” is the Rust build before this pass. Changes compare the revised median with each baseline. “Wins” counts the three blocks in which the revised median beat the previous build. An em dash indicates a missing or different 0.16.6 fixture.

| Fixture | 0.16.6 | Previous | Revised | vs previous | vs 0.16.6 | Wins | 0.16.6 p90 | Previous p90 | Revised p90 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| desktop/add-friend | 3.44 | 4.11 | 3.52 | -14.4% | +2.3% | 2 | 4.85 | 7.03 | 5.17 |
| desktop/call-7 | 7.32 | 7.83 | 6.59 | -15.9% | -10.0% | 2 | 8.56 | 10.52 | 7.91 |
| desktop/chat | 8.01 | 9.46 | 8.49 | -10.3% | +6.0% | 2 | 10.69 | 12.91 | 10.43 |
| desktop/circle | 16.27 | 19.04 | 16.95 | -11.0% | +4.1% | 3 | 18.21 | 29.49 | 19.36 |
| desktop/compose | 6.47 | 7.38 | 6.25 | -15.3% | -3.3% | 2 | 7.86 | 10.84 | 25.39 |
| desktop/contacts | 10.82 | 11.52 | 7.82 | -32.1% | -27.7% | 3 | 13.14 | 24.65 | 11.21 |
| desktop/emoji | 18.84 | 21.25 | 18.89 | -11.1% | +0.3% | 3 | 21.14 | 31.27 | 21.11 |
| desktop/files-1000 | 14.12 | 15.12 | 13.89 | -8.2% | -1.6% | 3 | 15.11 | 23.76 | 15.68 |
| desktop/group | 1.98 | 2.36 | 2.16 | -8.6% | +9.1% | 3 | 2.78 | 4.11 | 3.27 |
| desktop/home-8-unread | 19.80 | 23.45 | 20.36 | -13.2% | +2.8% | 3 | 21.77 | 39.70 | 48.56 |
| desktop/settings/about-app | 4.50 | 6.50 | 4.79 | -26.3% | +6.3% | 3 | 6.29 | 12.74 | 8.56 |
| desktop/settings/alerts | 12.48 | 16.98 | 13.50 | -20.5% | +8.2% | 3 | 14.45 | 27.02 | 15.22 |
| desktop/settings/conversations | 13.31 | 18.42 | 15.34 | -16.7% | +15.2% | 3 | 15.60 | 24.01 | 17.31 |
| desktop/settings/devices | 5.03 | 7.33 | 5.13 | -30.0% | +2.1% | 3 | 6.80 | 10.47 | 7.03 |
| desktop/settings/look | 15.02 | 20.82 | 15.34 | -26.3% | +2.1% | 3 | 17.78 | 39.72 | 17.35 |
| desktop/settings/network | 10.82 | 10.90 | 8.88 | -18.5% | -17.9% | 3 | 12.45 | 16.84 | 11.40 |
| desktop/settings/plugins | 20.06 | 22.57 | 20.19 | -10.5% | +0.6% | 3 | 26.98 | 33.87 | 21.25 |
| desktop/settings/presence | 1.95 | 2.60 | 1.91 | -26.5% | -2.1% | 3 | 3.23 | 3.84 | 3.01 |
| desktop/settings/security | 10.83 | 14.77 | 11.77 | -20.3% | +8.7% | 3 | 11.97 | 36.65 | 13.19 |
| desktop/settings/storage | 3.42 | 5.25 | 3.40 | -35.2% | -0.4% | 3 | 5.16 | 8.58 | 4.58 |
| desktop/settings/voice | 14.12 | 17.96 | 14.19 | -21.0% | +0.5% | 3 | 16.14 | 33.15 | 16.36 |
| desktop/settings/work-apps | — | 12.46 | 10.86 | -12.9% | — | 3 | — | 19.49 | 11.72 |
| desktop/settings/you | 6.71 | 8.16 | 6.30 | -22.8% | -6.1% | 3 | 9.71 | 13.72 | 8.09 |
| ghost-light/account-confirm | 6.33 | 7.07 | 6.63 | -6.2% | +4.8% | 2 | 8.01 | 9.46 | 9.73 |
| ghost-light/account-confirm-typed | 6.63 | 7.50 | 6.88 | -8.2% | +3.9% | 3 | 8.16 | 8.82 | 7.85 |
| ghost-light/account-create | 4.89 | 4.92 | 4.66 | -5.4% | -4.8% | 2 | 6.47 | 6.00 | 5.54 |
| ghost-light/account-devices | 3.50 | 3.51 | 3.37 | -3.9% | -3.7% | 3 | 5.14 | 5.00 | 5.24 |
| ghost-light/account-done | 3.02 | 3.16 | 2.94 | -6.9% | -2.6% | 3 | 4.54 | 4.12 | 3.27 |
| ghost-light/account-me | 9.52 | 11.78 | 10.40 | -11.7% | +9.2% | 3 | 11.66 | 17.20 | 11.96 |
| ghost-light/account-me-signed-in | 11.28 | 13.11 | 11.75 | -10.4% | +4.1% | 3 | 13.21 | 15.17 | 12.90 |
| ghost-light/account-show-words | 3.59 | 4.23 | 3.71 | -12.2% | +3.5% | 2 | 5.22 | 7.11 | 7.58 |
| ghost-light/account-signin | 11.97 | 12.06 | 11.65 | -3.4% | -2.7% | 2 | 36.48 | 15.08 | 13.88 |
| ghost-light/account-signin-code | 11.19 | 12.55 | 11.54 | -8.1% | +3.1% | 2 | 14.62 | 15.49 | 18.11 |
| ghost-light/account-signin-waiting | 8.96 | 8.77 | 7.93 | -9.5% | -11.4% | 2 | 11.03 | 12.40 | 11.06 |
| ghost-light/account-signin-words | 11.33 | 11.26 | 11.65 | +3.5% | +2.8% | 1 | 15.44 | 15.60 | 15.14 |
| ghost-light/account-words | 4.11 | 4.28 | 3.83 | -10.5% | -6.7% | 3 | 5.49 | 5.72 | 6.13 |
| ghost-light/archived-wide | 54.70 | 59.91 | 53.55 | -10.6% | -2.1% | 3 | 76.09 | 79.50 | 64.69 |
| ghost-light/circle | 4.03 | 4.31 | 4.27 | -1.1% | +5.8% | 2 | 6.64 | 5.20 | 5.89 |
| ghost-light/circle-arrange | 3.48 | 4.08 | 3.43 | -16.0% | -1.3% | 3 | 4.58 | 5.21 | 4.56 |
| ghost-light/circle-dock | 29.73 | 34.49 | 31.21 | -9.5% | +5.0% | 3 | 38.45 | 46.34 | 38.32 |
| ghost-light/circle-dock-wide | 62.77 | 68.88 | 63.47 | -7.9% | +1.1% | 3 | 70.86 | 105.10 | 98.10 |
| ghost-light/circle-invite | — | 6.47 | 5.60 | -13.4% | — | 3 | — | 13.12 | 9.50 |
| ghost-light/circle-invite-banner | 25.89 | 30.36 | 26.61 | -12.3% | +2.8% | 3 | 30.43 | 34.32 | 29.21 |
| ghost-light/circle-invites-tab | 24.12 | 28.94 | 25.59 | -11.6% | +6.1% | 3 | 30.91 | 33.70 | 33.01 |
| ghost-light/circle-list | 6.83 | 7.43 | 7.11 | -4.3% | +4.1% | 3 | 7.66 | 8.75 | 8.06 |
| ghost-light/circle-list-wide | 6.86 | 7.93 | 7.19 | -9.3% | +4.8% | 3 | 8.10 | 9.04 | 8.08 |
| ghost-light/circle-members | 3.17 | 3.44 | 3.11 | -9.7% | -1.9% | 2 | 4.80 | 4.79 | 4.39 |
| ghost-light/circle-settings | 11.75 | 11.91 | 11.29 | -5.2% | -3.9% | 3 | 13.02 | 13.51 | 12.50 |
| ghost-light/circle-space-new | 8.86 | 9.57 | 8.73 | -8.8% | -1.4% | 3 | 10.86 | 11.49 | 10.05 |
| ghost-light/circle-space-new-wide | 9.21 | 10.29 | 9.05 | -12.1% | -1.7% | 3 | 10.86 | 13.26 | 11.44 |
| ghost-light/circle-wide | 68.69 | 73.90 | 69.26 | -6.3% | +0.8% | 3 | 100.35 | 116.05 | 104.90 |
| ghost-light/circles-tab | 22.65 | 25.59 | 23.25 | -9.2% | +2.6% | 3 | 27.95 | 31.12 | 26.11 |
| ghost-light/circles-tab-wide | 41.33 | 45.63 | 41.92 | -8.1% | +1.4% | 3 | 50.48 | 62.36 | 50.55 |
| ghost-light/contacts | 11.02 | 11.36 | 10.79 | -5.0% | -2.1% | 3 | 13.40 | 14.76 | 12.17 |
| ghost-light/contacts-friends | 11.26 | 11.47 | 10.79 | -5.9% | -4.2% | 2 | 15.50 | 14.06 | 12.57 |
| ghost-light/conversations | 24.87 | 29.18 | 25.50 | -12.6% | +2.5% | 3 | 38.47 | 35.50 | 28.58 |
| ghost-light/conversations-narrow | 23.12 | 27.33 | 24.88 | -9.0% | +7.6% | 3 | 29.18 | 35.88 | 28.70 |
| ghost-light/files | 10.17 | 11.41 | 10.54 | -7.6% | +3.7% | 3 | 12.44 | 16.18 | 11.47 |
| ghost-light/files-activity | 12.45 | 14.13 | 12.85 | -9.1% | +3.2% | 3 | 16.36 | 17.09 | 15.18 |
| ghost-light/files-activity-wide | 13.91 | 15.58 | 14.30 | -8.2% | +2.8% | 3 | 16.36 | 19.33 | 16.41 |
| ghost-light/files-drop-hint | 44.68 | 48.80 | 43.53 | -10.8% | -2.6% | 3 | 55.31 | 76.27 | 47.89 |
| ghost-light/files-empty | 4.71 | 5.30 | 4.96 | -6.6% | +5.1% | 3 | 6.31 | 6.44 | 6.12 |
| ghost-light/files-grid | 15.52 | 18.35 | 16.81 | -8.4% | +8.3% | 3 | 20.58 | 29.88 | 23.14 |
| ghost-light/files-grid-wide | 18.93 | 20.58 | 19.56 | -4.9% | +3.4% | 2 | 24.09 | 27.73 | 22.79 |
| ghost-light/files-preview | 2.42 | 2.66 | 2.41 | -9.4% | -0.2% | 3 | 3.44 | 4.38 | 3.66 |
| ghost-light/files-preview-pdf | 2.94 | 2.97 | 2.87 | -3.5% | -2.5% | 3 | 3.85 | 4.17 | 3.90 |
| ghost-light/files-share-in | 27.38 | 31.72 | 28.08 | -11.5% | +2.6% | 3 | 33.00 | 65.91 | 33.60 |
| ghost-light/files-uploading | 11.90 | 13.38 | 12.65 | -5.4% | +6.4% | 3 | 15.90 | 15.45 | 16.81 |
| ghost-light/files-wide | 11.31 | 12.52 | 11.82 | -5.6% | +4.5% | 3 | 15.73 | 17.79 | 13.14 |
| ghost-light/frame-wide | 43.93 | 47.11 | 43.71 | -7.2% | -0.5% | 3 | 56.39 | 65.97 | 48.15 |
| ghost-light/group | 15.12 | 18.17 | 17.35 | -4.5% | +14.8% | 3 | 18.24 | 21.84 | 19.80 |
| ghost-light/group-narrow | 14.92 | 17.73 | 16.71 | -5.7% | +12.0% | 3 | 18.63 | 23.44 | 20.87 |
| ghost-light/group-wide | 15.05 | 18.09 | 16.44 | -9.1% | +9.2% | 3 | 20.03 | 22.74 | 22.49 |
| ghost-light/inbox | 9.48 | 10.77 | 9.80 | -9.0% | +3.3% | 3 | 11.77 | 13.07 | 11.18 |
| ghost-light/inbox-scrolled | 22.90 | 25.28 | 23.81 | -5.8% | +4.0% | 3 | 26.43 | 29.16 | 33.55 |
| ghost-light/market-review-item | 11.47 | 10.24 | 9.63 | -5.9% | -16.0% | 2 | 13.47 | 12.52 | 10.75 |
| ghost-light/marketplace | 18.37 | 19.06 | 18.24 | -4.3% | -0.7% | 2 | 22.45 | 23.09 | 20.60 |
| ghost-light/new-circle | 16.70 | 18.22 | 16.64 | -8.7% | -0.4% | 3 | 20.04 | 22.69 | 19.42 |
| ghost-light/new-circle-wide | 16.82 | 18.63 | 17.62 | -5.4% | +4.7% | 3 | 19.35 | 26.23 | 24.35 |
| ghost-light/plugin-detail | 36.76 | 40.02 | 36.49 | -8.8% | -0.7% | 2 | 44.81 | 57.50 | 70.92 |
| ghost-light/plugin-detail-dev | 25.05 | 26.99 | 26.16 | -3.1% | +4.4% | 2 | 30.82 | 31.90 | 32.32 |
| ghost-light/plugin-detail-listing | 26.75 | 27.72 | 26.12 | -5.8% | -2.3% | 3 | 66.86 | 36.56 | 35.30 |
| ghost-light/plugin-detail-spam | 47.09 | 51.73 | 48.38 | -6.5% | +2.7% | 3 | 63.52 | 66.22 | 59.95 |
| ghost-light/plugin-submit | 26.32 | 21.89 | 20.15 | -8.0% | -23.4% | 3 | 32.31 | 28.55 | 23.70 |
| ghost-light/plugins | 18.68 | 19.38 | 18.25 | -5.8% | -2.3% | 3 | 26.19 | 24.02 | 24.94 |
| ghost-light/plugins-desktop | 45.41 | 48.17 | 44.47 | -7.7% | -2.1% | 3 | 77.93 | 64.38 | 71.47 |
| ghost-light/settings | 11.98 | 14.13 | 12.91 | -8.6% | +7.8% | 3 | 14.65 | 18.82 | 14.43 |
| ghost-light/settings-appearance | 16.41 | 18.48 | 17.12 | -7.4% | +4.3% | 3 | 21.63 | 21.31 | 19.24 |
| ghost-light/settings-side-wide | 61.79 | 66.18 | 62.81 | -5.1% | +1.7% | 2 | 96.77 | 80.38 | 103.82 |
| ghost-light/space | 11.52 | 13.46 | 12.53 | -6.9% | +8.7% | 3 | 15.12 | 17.55 | 14.23 |
| ghost-light/space-members | 2.77 | 2.99 | 2.91 | -2.6% | +4.9% | 2 | 4.03 | 4.05 | 3.91 |
| ghost-light/space-room | 11.15 | 13.63 | 12.54 | -8.0% | +12.5% | 2 | 14.98 | 16.52 | 14.46 |
| ghost-light/space-room-wide | 10.80 | 13.02 | 12.21 | -6.2% | +13.0% | 2 | 13.85 | 16.19 | 14.33 |
| ghost-light/space-scrolled | 31.46 | 36.57 | 33.12 | -9.4% | +5.3% | 3 | 37.92 | 50.97 | 45.13 |
| ghost-light/space-text-about | 9.45 | 11.56 | 10.94 | -5.3% | +15.8% | 3 | 13.54 | 15.05 | 12.16 |
| ghost-light/thread | 14.86 | 17.78 | 16.85 | -5.2% | +13.4% | 3 | 17.18 | 22.11 | 18.97 |
| ghost-light/thread-narrow | 14.88 | 17.23 | 16.90 | -1.9% | +13.6% | 2 | 17.05 | 21.97 | 20.31 |
| ghost-light/thread-scrolled | 20.99 | 24.51 | 23.07 | -5.9% | +9.9% | 3 | 26.27 | 29.97 | 26.42 |
| ghost-light/thread-scrolled-360 | 20.61 | 24.13 | 22.88 | -5.2% | +11.0% | 3 | 25.63 | 32.04 | 25.79 |
| ghost-light/thread-scrolled-wide | 22.32 | 26.04 | 24.69 | -5.2% | +10.6% | 3 | 29.02 | 30.57 | 29.20 |
| ghost-light/translate-settings | 10.96 | 12.11 | 11.52 | -4.9% | +5.0% | 3 | 12.57 | 13.20 | 12.76 |
| ghost-light/translated | 15.35 | 18.16 | 17.18 | -5.4% | +11.9% | 3 | 17.76 | 22.47 | 21.42 |
| ghost-light/translated-inbox | 8.79 | 9.91 | 9.16 | -7.7% | +4.2% | 3 | 11.31 | 11.43 | 10.91 |
| phone-rtl/add-friend | 4.05 | 4.22 | 4.56 | +8.0% | +12.4% | 2 | 5.14 | 5.63 | 7.32 |
| phone-rtl/call-7 | 8.07 | 8.52 | 8.43 | -1.0% | +4.5% | 1 | 9.41 | 11.67 | 14.24 |
| phone-rtl/chat | 9.34 | 9.93 | 9.88 | -0.5% | +5.8% | 2 | 11.14 | 11.95 | 21.32 |
| phone-rtl/circle | 18.84 | 19.07 | 20.39 | +6.9% | +8.2% | 1 | 22.64 | 28.40 | 30.52 |
| phone-rtl/compose | 7.42 | 7.59 | 7.60 | +0.2% | +2.4% | 2 | 9.61 | 9.85 | 11.17 |
| phone-rtl/contacts | 12.34 | 11.69 | 8.94 | -23.6% | -27.6% | 3 | 15.29 | 15.79 | 14.54 |
| phone-rtl/emoji | 19.70 | 20.58 | 20.40 | -0.9% | +3.6% | 2 | 24.80 | 25.81 | 34.87 |
| phone-rtl/files-1000 | 11.50 | 11.70 | 11.93 | +2.0% | +3.7% | 2 | 13.28 | 14.22 | 19.60 |
| phone-rtl/group | 2.41 | 2.38 | 2.20 | -7.6% | -8.9% | 2 | 3.54 | 3.52 | 3.84 |
| phone-rtl/home-8-unread | 21.76 | 23.36 | 22.68 | -2.9% | +4.2% | 1 | 24.91 | 28.58 | 39.11 |
| phone-rtl/settings/about-app | 4.97 | 6.41 | 6.12 | -4.5% | +23.1% | 2 | 6.98 | 8.46 | 8.52 |
| phone-rtl/settings/alerts | 12.42 | 14.93 | 14.30 | -4.2% | +15.2% | 2 | 14.90 | 18.60 | 20.78 |
| phone-rtl/settings/conversations | 13.71 | 16.48 | 15.64 | -5.1% | +14.1% | 2 | 18.75 | 19.63 | 23.89 |
| phone-rtl/settings/devices | 6.13 | 6.81 | 5.92 | -13.1% | -3.4% | 2 | 8.56 | 10.10 | 10.42 |
| phone-rtl/settings/look | 16.02 | 17.52 | 17.38 | -0.8% | +8.4% | 2 | 23.33 | 24.17 | 30.39 |
| phone-rtl/settings/network | 6.55 | 6.75 | 6.44 | -4.5% | -1.7% | 2 | 7.80 | 8.79 | 10.34 |
| phone-rtl/settings/plugins | 21.16 | 22.92 | 23.31 | +1.7% | +10.1% | 2 | 24.63 | 32.58 | 33.23 |
| phone-rtl/settings/presence | 2.45 | 2.45 | 2.81 | +14.6% | +14.5% | 0 | 3.87 | 4.53 | 4.65 |
| phone-rtl/settings/security | 12.92 | 13.40 | 13.57 | +1.3% | +5.1% | 2 | 17.06 | 16.85 | 26.36 |
| phone-rtl/settings/storage | 4.10 | 4.87 | 4.86 | -0.1% | +18.5% | 2 | 6.71 | 6.75 | 6.65 |
| phone-rtl/settings/voice | 14.31 | 14.63 | 14.27 | -2.4% | -0.3% | 2 | 18.00 | 18.40 | 22.59 |
| phone-rtl/settings/work-apps | — | 11.77 | 11.17 | -5.1% | — | 2 | — | 15.14 | 16.66 |
| phone-rtl/settings/you | 8.02 | 9.11 | 8.88 | -2.5% | +10.7% | 1 | 9.97 | 11.44 | 13.14 |
