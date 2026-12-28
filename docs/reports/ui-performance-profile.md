# Opening Uplink screens in profile mode

**The updated app used about 5% less UI time to open the tested screens on this Mac.** All four full comparisons favored the updated version. The reductions ranged from 1.9% to 7.2%. Across all visits, the average cost of the first three frames fell from 10.77 to 10.31 ms per opening (4.2%). Using the median for each screen, the total fell 5.1%. Of 124 matched screens, 75 got faster and 49 got slower. The median screen improved 2.5%.

The first frame took 10.3% less UI work in aggregate. The three frames together used 8.0% less raster time. The biggest repeatable gains included the Circle invite picker, the marketplace review page, desktop Appearance and narrow group chat. The 95th percentile for UI work fell from 12.19 to 11.30 ms. Frames above 16.67 ms dropped from 180 to 142 out of 7,440 per version. The median individual UI frame rose from 1.83 to 1.95 ms and the maximum rose from 36.65 to 40.69 ms. The lowest screen median for the first frame was 1.12 ms for desktop Group. For 104 of the 124 screens, the third UI frame took less than 1 ms at the median.

## What still costs time

Narrow Conversations was the only screen at least 5% and 0.25 ms slower in all four full comparisons. The pooled median rose from 10.25 to 11.23 ms. The separate follow-up reversed that result, from 12.28 to 11.63 ms. These are measurements of the same screen surrounded by different workloads.

The two largest increases in pooled median time were Share into Files (13.34 to 18.07 ms) and Plugins (10.77 to 14.88 ms). Both changed direction when I changed the order. Opening Settings in the wide shell was slower in each order by 0.39 to 4.19 ms. Its median across all visits went from 17.37 to 20.04 ms. The separate check on this screen found 21.86 to 21.46 ms. A median of pooled samples can differ from the individual order comparisons when their distributions differ.

Files grid deserves attention. Its pooled median rose from 9.22 to 11.42 ms. The new screen asks the core for the sorted page asynchronously. In the 30-screen check, the median first frame fell from 4.53 to 1.28 ms in forward order, while frame two grew from 1.28 to 3.91 ms. Measuring only the first frame misses work that moved later. The back-to-back check also found a smaller slowdown on this screen (6.82 to 7.48 ms), while its p90 improved from 9.62 to 8.30 ms.

The same check put desktop Alerts at 13.27 ms, up from 11.98 ms. It went the other way in the full comparison, from 12.67 to 12.25 ms. The wide circle dock, desktop Plugins, desktop Add Friend and narrow Home all had lower medians in the back-to-back check. No screen was at least 5% and 0.25 ms slower in every full and focused comparison in which it appeared.

The original [account-page pauses](ui-performance-followup.md) did not recur in the measured frames. The current signed-out and signed-in screens took 11.09 and 10.75 ms over three frames in the full comparison, up from 10.08 and 10.21 ms. No visit to either state in those four sessions exceeded 14 ms in the current version. This timing excludes time spent waiting on account services.

## What changed

- The conversation list shares Rust's answer for tabs, filters and hidden counts when the ordered columns, counts and visibility switches still match. Threads skip classification for unused plugin slots. Quick Actions can scan the words directly. A replacement message widget still gets the full tag set.
- Direct Settings links create the destination and any parent page from the current catalog. Search still gets the entire catalog. Alerts looks up the Quiet hours page directly. The plugin shelf reuses placement and card decisions while checking the current switches and permissions. Opening actions still consults the core.
- Settings reuses the bookkeeping for an identical sequence of phone replies. Phone data is read again on each refresh. Tests change the order of those replies.
- Home shares panel filters within a build, avoids hashing transcripts for an empty local summary store, and skips sender and media work for empty histories. Synced answers still take priority. Offscreen thread rows no longer allocate automatic keep-alive wrappers. The existing focus handler keeps the rows mounted when using the keyboard.
- Avatars skip lookups into empty indexes and skip ranking when only one network had an answer. Spaces resolve a room once when taking a hold, use its current message index, share decisions based on the full set of boolean inputs and avoid listening for translations on ineligible messages.

These changes are in the Flutter UI and the calls it makes into Rust. The [previous measurements](ui-performance-screen-timings.md) used the Flutter test runner and a different clock. Do not compare those milliseconds directly with these profile results. They leave the core at `bf93e2c`. The comparison includes all changes since 0.16.6. It cannot isolate the effect of changing languages.

## How to read the measurements

I used the macOS profile builds of `v0.16.6` (`b8ed1e536`) and this branch (0.17.0 development, starting from `efb382bf2`). Both ran on the same 10-core Apple M5 with 24 GB, macOS 27.0, Flutter 3.47.6 and Impeller Metal. The build hook selected the release Rust library. The profile runner checked `kProfileMode` and the 2764 × 1846 physical window size. I ran one app at a time, with compilation, analysis and coverage outside the timed runs.

The native app hosted the screens from `test/release_ui_test.dart` and `test/themes_test.dart` with synthetic offline accounts. The narrow right-to-left and phone-sized layouts ran on the Mac. Each visit mounted a page, then requested two further frames with 8 ms pump delays. The runner matched Flutter's frame numbers to engine timings, checked the fixture, and removed the page. Setup, assertion and teardown time are excluded. The full series covers 2,480 matched visits per build and 7,440 frame records per build, before the separate focused check. All frame samples in each comparison were retained.

The comparison uses 22 desktop, 22 narrow right-to-left and 80 light-theme fixtures. For Circle invite I mounted the same people picker with the search field and QR code in both builds. Circle settings changed layout between releases, so there is also a calculation without it. Two Work apps fixtures exist only in the new build. I excluded them from all matched numbers.

The short sessions used one warm-up and three measured visits per screen in each order. Long sessions used two warm-ups and seven measured visits in each order. Starting positions rotate within a run. Both versions ran forward and in reverse in independent processes. The four baseline sessions ran before the final four current sessions. The separate 30-screen follow-up alternated the version that ran first between the forward and reverse orders. The two sessions of each length can differ in machine load, and each screen has the same weight regardless of how often people use it.

The benchmark measures frame work during scripted screen openings. It does not measure cold launch, networking, battery, scrolling through a live account, native phone performance or time until every asynchronous request finishes. A first frame can show a loading state. The three-frame measure catches more of this work. Treat small differences cautiously.

## Benchmark checks

In early long runs the current app appeared to save about 30% of the UI time, while using progressively more CPU. A separate VM profile showed that simulated devices from the two light-theme Contacts screens were repeatedly joining the same in-memory relay with the same identity. Closing the screen had left the previous phone connected. The fix shuts down Friends, disconnects the simulated device, closes its chats and ends its core. A regression test checks that each visit has two friends, only one phone is connected and no previous phone comes back. The real app's networking is unchanged. In the two corrected long runs the highest CPU sample during the measured light-theme rounds was 54.2% of one core. The control run with the earlier simulated devices still connected had exceeded 100%. CPU snapshots served only to diagnose the benchmark.

I replaced all four affected current-build sessions. The 0.16.6 fixture starts an asynchronous directory refresh and never opens these connections. The updated fixture waits for the directory before mounting. This changes which setup work can overlap drawing, so the sensitivity table also excludes both Contacts theme fixtures. That leaves a 4.6% improvement. Removing Circle invite and Circle settings as well leaves a 3.8% improvement. The 30-screen follow-up uses the same app code and excludes the two affected fixtures. Desktop Contacts uses the separate release UI fixture.

App and bindings analysis passed. The localization check and the 2,081 focused tests passed. Another 45 checks passed with the theme suite filtered to both Contacts screenshots and the new lifecycle test. Strict UI coverage reached all 1,504 render methods and 96,708 measured lines. Coverage combines fresh hits for the changed areas with existing hits mapped to unchanged lines. It measures execution. Assertions cover only the behaviors exercised by the tests.

## Screen opening costs

The first table weights each of the 124 common fixtures equally. It adds up the per-screen median duration in milliseconds. “Lower” counts screens with a lower current median. The mean rows also use all visits, including outliers. Negative changes mean less work.

| Frames and build stage | 0.16.6 ms | Current ms | Change | Lower |
| --- | ---: | ---: | ---: | ---: |
| Combined, first frame UI | 862.36 | 773.40 | -10.3% | 79 |
| Combined, three frames UI | 1317.03 | 1249.93 | -5.1% | 75 |
| Combined, three frames raster | 276.47 | 254.49 | -8.0% | 78 |
| Combined, three frames UI using means | 1334.98 | 1278.65 | -4.2% | — |
| Short, first frame UI | 863.07 | 751.64 | -12.9% | 70 |
| Short, three frames UI | 1312.02 | 1220.94 | -6.9% | 66 |
| Short, three frames raster | 276.03 | 262.36 | -5.0% | 73 |
| Short, three frames UI using means | 1324.54 | 1262.45 | -4.7% | — |
| Long, first frame UI | 857.87 | 777.35 | -9.4% | 75 |
| Long, three frames UI | 1312.33 | 1258.71 | -4.1% | 70 |
| Long, three frames raster | 276.51 | 254.61 | -7.9% | 77 |
| Long, three frames UI using means | 1339.46 | 1285.59 | -4.0% | — |

### By layout

| Fixture group | 0.16.6 ms | Current ms | Change | Lower |
| --- | ---: | ---: | ---: | ---: |
| Combined, desktop (22) | 222.44 | 205.56 | -7.6% | 17 |
| Combined, narrow RTL (22) | 208.60 | 200.46 | -3.9% | 13 |
| Combined, light theme (80) | 885.99 | 843.91 | -4.7% | 45 |
| Short, desktop (22) | 205.50 | 187.99 | -8.5% | 11 |
| Short, narrow RTL (22) | 214.17 | 191.48 | -10.6% | 13 |
| Short, light theme (80) | 892.35 | 841.48 | -5.7% | 42 |
| Long, desktop (22) | 223.12 | 207.70 | -6.9% | 12 |
| Long, narrow RTL (22) | 203.41 | 192.17 | -5.5% | 14 |
| Long, light theme (80) | 885.80 | 858.83 | -3.0% | 44 |

### Sensitivity to run length and order

| Three frames on the UI thread | 0.16.6 ms | Current ms | Change | Lower |
| --- | ---: | ---: | ---: | ---: |
| Short, forward | 1294.72 | 1269.62 | -1.9% | 66 |
| Short, reverse | 1342.58 | 1246.12 | -7.2% | 75 |
| Long, forward | 1366.88 | 1285.38 | -6.0% | 72 |
| Long, reverse | 1341.11 | 1292.63 | -3.6% | 65 |
| Combined without the two Contacts theme fixtures | 1295.77 | 1236.52 | -4.6% | 73 |
| Combined without those or Circle invite and settings | 1269.34 | 1220.68 | -3.8% | 71 |
| Short without Circle settings | 1297.76 | 1207.55 | -7.0% | 65 |
| Long without Circle settings | 1296.21 | 1246.21 | -3.9% | 69 |

The following table sums UI time for the 80 light-theme fixtures by measured round. Both visit orders contribute equally.

| Long run | 0.16.6 ms | Current ms | Change |
| --- | ---: | ---: | ---: |
| 1 | 911.58 | 894.43 | -1.9% |
| 2 | 914.64 | 905.83 | -1.0% |
| 3 | 959.39 | 931.19 | -2.9% |
| 4 | 937.30 | 867.56 | -7.4% |
| 5 | 903.64 | 895.36 | -0.9% |
| 6 | 933.85 | 893.70 | -4.3% |
| 7 | 912.09 | 890.88 | -2.3% |

## Individual frame timings

Flutter UI time includes build, layout and paint. Raster measures engine rendering. Total span also includes waiting in the frame pipeline. The intervals overlap. The 16.67 ms threshold is a reference for 60 Hz. Counting frames above it cannot tell us which frames the display dropped.

| Run and stage | Frames | Median ms | p90 ms | p95 ms | p99 ms | Max ms | Over 16.67 ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Combined, UI, 0.16.6 | 7440 | 1.83 | 9.19 | 12.19 | 20.25 | 36.65 | 180 |
| Combined, UI, current | 7440 | 1.95 | 8.59 | 11.30 | 19.69 | 40.69 | 142 |
| Combined, raster, 0.16.6 | 7440 | 0.64 | 1.19 | 1.53 | 3.19 | 10.25 | 0 |
| Combined, raster, current | 7440 | 0.60 | 1.12 | 1.43 | 3.00 | 9.54 | 0 |
| Combined, total span, 0.16.6 | 7440 | 2.81 | 10.22 | 13.55 | 21.50 | 37.57 | 222 |
| Combined, total span, current | 7440 | 2.82 | 9.67 | 12.78 | 20.91 | 41.57 | 191 |
| Short, UI, 0.16.6 | 2232 | 1.84 | 9.16 | 12.12 | 20.25 | 36.05 | 50 |
| Short, UI, current | 2232 | 1.94 | 8.52 | 11.15 | 18.86 | 39.09 | 38 |
| Short, raster, 0.16.6 | 2232 | 0.64 | 1.19 | 1.53 | 3.28 | 10.25 | 0 |
| Short, raster, current | 2232 | 0.60 | 1.13 | 1.50 | 3.39 | 9.37 | 0 |
| Short, total span, 0.16.6 | 2232 | 2.83 | 10.26 | 13.51 | 21.58 | 37.22 | 64 |
| Short, total span, current | 2232 | 2.83 | 9.49 | 12.36 | 20.46 | 39.83 | 54 |
| Long, UI, 0.16.6 | 5208 | 1.82 | 9.24 | 12.25 | 20.20 | 36.65 | 130 |
| Long, UI, current | 5208 | 1.96 | 8.63 | 11.46 | 20.08 | 40.69 | 104 |
| Long, raster, 0.16.6 | 5208 | 0.64 | 1.19 | 1.53 | 3.17 | 9.64 | 0 |
| Long, raster, current | 5208 | 0.60 | 1.11 | 1.39 | 2.87 | 9.54 | 0 |
| Long, total span, 0.16.6 | 5208 | 2.81 | 10.22 | 13.58 | 21.40 | 37.57 | 158 |
| Long, total span, current | 5208 | 2.82 | 9.73 | 12.98 | 20.99 | 41.57 | 137 |

### Where UI work fell below one millisecond

Each count is out of the same 124 screens. These are per-screen medians across all 20 measured visits per version. The additional frames can be idle.

| Stage | 0.16.6 | Current |
| --- | ---: | ---: |
| Frame 1 | 0 | 0 |
| Frame 2 | 48 | 44 |
| Frame 3 | 111 | 104 |
| Three-frame sum | 0 | 0 |

## Consistency across sessions

I flagged screens where the three-frame UI median moved by at least 5% and 0.25 ms in the same direction in all four comparisons. These thresholds help identify repeatable differences. They are descriptive and do not establish statistical significance.

### Higher cost (1)

| Screen | 0.16.6 ms | Current ms | Change | Short forward Δ | Short reverse Δ | Long forward Δ | Long reverse Δ |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| ghost-light/conversations-narrow | 10.25 | 11.23 | +9.5% | +0.53 | +1.58 | +0.97 | +5.97 |

### Lower cost (11)

| Screen | 0.16.6 ms | Current ms | Change | Short forward Δ | Short reverse Δ | Long forward Δ | Long reverse Δ |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| ghost-light/circle-invite | 11.23 | 3.09 | -72.5% | -7.26 | -5.60 | -7.58 | -4.77 |
| ghost-light/market-review-item | 11.21 | 5.23 | -53.4% | -2.53 | -3.94 | -4.56 | -7.71 |
| ghost-light/contacts-friends | 12.35 | 6.99 | -43.4% | -9.03 | -3.85 | -4.70 | -3.11 |
| desktop/settings/look | 13.90 | 8.94 | -35.6% | -1.11 | -1.27 | -2.83 | -7.54 |
| ghost-light/plugin-submit | 13.47 | 9.01 | -33.2% | -1.69 | -6.17 | -0.76 | -4.69 |
| ghost-light/group-narrow | 13.27 | 9.75 | -26.5% | -2.74 | -5.43 | -3.14 | -2.86 |
| ghost-light/circle-invite-banner | 12.83 | 9.94 | -22.5% | -2.69 | -1.01 | -1.49 | -3.30 |
| ghost-light/contacts | 8.91 | 6.42 | -28.0% | -1.01 | -4.85 | -2.00 | -5.08 |
| ghost-light/circle-list-wide | 5.92 | 4.50 | -24.0% | -1.84 | -4.30 | -1.29 | -0.51 |
| phone-rtl/settings/network | 7.49 | 6.38 | -14.8% | -2.58 | -1.63 | -1.45 | -0.82 |
| ghost-light/thread-narrow | 7.43 | 7.00 | -5.8% | -0.41 | -5.58 | -1.02 | -2.16 |


## All matched screens

Each number is in milliseconds. UI is the median of the three-frame UI sum per visit. First and Raster show the short-run median for the first UI frame and the three-frame raster sum respectively. Combined pools all 20 visits per screen per version. Short sessions give six samples per screen per version, long sessions give fourteen.

| Fixture | Combined old | Combined new | Change | Short UI old | Short UI new | Change | First old | First new | Raster old | Raster new | Long UI old | Long UI new | Change |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| desktop/add-friend | 3.69 | 3.93 | +6.4% | 3.27 | 3.39 | +3.9% | 2.19 | 2.24 | 1.76 | 1.86 | 3.97 | 4.11 | +3.6% |
| desktop/call-7 | 7.14 | 4.01 | -43.8% | 7.91 | 5.08 | -35.8% | 7.43 | 4.38 | 6.35 | 8.32 | 6.69 | 4.01 | -40.0% |
| desktop/chat | 5.02 | 6.66 | +32.8% | 4.24 | 5.19 | +22.3% | 3.79 | 4.60 | 1.38 | 1.85 | 6.27 | 7.23 | +15.3% |
| desktop/circle | 13.24 | 12.29 | -7.1% | 9.58 | 8.46 | -11.7% | 6.57 | 5.73 | 1.61 | 1.83 | 13.41 | 12.55 | -6.5% |
| desktop/compose | 8.50 | 8.40 | -1.2% | 8.63 | 8.67 | +0.4% | 7.17 | 7.20 | 2.18 | 1.66 | 8.36 | 8.30 | -0.7% |
| desktop/contacts | 10.82 | 10.11 | -6.5% | 7.21 | 7.63 | +5.9% | 6.09 | 5.71 | 1.18 | 2.07 | 11.19 | 10.11 | -9.6% |
| desktop/emoji | 18.16 | 16.05 | -11.6% | 18.23 | 11.73 | -35.7% | 17.48 | 11.16 | 2.49 | 2.07 | 16.17 | 18.46 | +14.2% |
| desktop/files-1000 | 9.25 | 9.98 | +7.9% | 9.89 | 6.46 | -34.7% | 9.55 | 6.13 | 1.89 | 1.48 | 9.25 | 10.55 | +14.0% |
| desktop/group | 2.51 | 1.42 | -43.3% | 2.25 | 2.90 | +28.5% | 1.75 | 2.30 | 1.78 | 1.83 | 2.51 | 1.31 | -47.9% |
| desktop/home-8-unread | 19.45 | 18.75 | -3.6% | 19.23 | 19.37 | +0.7% | 2.84 | 3.49 | 2.30 | 2.82 | 19.45 | 18.39 | -5.5% |
| desktop/settings/about-app | 5.76 | 5.19 | -9.9% | 6.83 | 5.96 | -12.7% | 4.70 | 4.09 | 2.55 | 2.21 | 4.20 | 4.92 | +17.2% |
| desktop/settings/alerts | 12.67 | 12.25 | -3.3% | 10.81 | 11.22 | +3.8% | 4.46 | 4.78 | 1.99 | 1.98 | 13.93 | 12.25 | -12.0% |
| desktop/settings/conversations | 14.84 | 13.47 | -9.2% | 9.67 | 15.16 | +56.7% | 4.96 | 8.05 | 1.58 | 2.43 | 18.27 | 11.46 | -37.3% |
| desktop/settings/devices | 7.56 | 7.76 | +2.6% | 7.83 | 7.51 | -4.1% | 4.41 | 4.56 | 2.38 | 2.12 | 7.31 | 8.06 | +10.2% |
| desktop/settings/look | 13.90 | 8.94 | -35.6% | 9.54 | 11.01 | +15.5% | 4.84 | 5.27 | 2.31 | 2.21 | 14.38 | 8.21 | -42.9% |
| desktop/settings/network | 11.40 | 10.10 | -11.4% | 11.31 | 10.19 | -9.9% | 8.43 | 8.58 | 15.35 | 15.44 | 11.45 | 10.10 | -11.8% |
| desktop/settings/plugins | 20.11 | 19.03 | -5.4% | 18.83 | 19.03 | +1.1% | 18.32 | 18.45 | 3.34 | 3.69 | 20.11 | 18.96 | -5.7% |
| desktop/settings/presence | 2.61 | 2.53 | -3.1% | 2.86 | 3.41 | +19.0% | 2.55 | 3.22 | 2.12 | 1.66 | 1.93 | 2.42 | +25.3% |
| desktop/settings/security | 11.11 | 9.66 | -13.1% | 11.46 | 9.65 | -15.7% | 5.48 | 4.49 | 2.34 | 1.86 | 11.11 | 9.77 | -12.1% |
| desktop/settings/storage | 5.03 | 5.00 | -0.7% | 5.20 | 4.90 | -5.9% | 3.28 | 3.40 | 2.08 | 2.10 | 4.97 | 5.00 | +0.6% |
| desktop/settings/voice | 11.87 | 11.30 | -4.8% | 11.87 | 5.77 | -51.4% | 9.18 | 4.05 | 1.93 | 1.40 | 11.67 | 12.10 | +3.7% |
| desktop/settings/you | 7.82 | 8.72 | +11.5% | 8.86 | 5.28 | -40.4% | 4.83 | 2.23 | 2.71 | 1.66 | 6.51 | 9.42 | +44.6% |
| ghost-light/account-confirm | 10.24 | 9.95 | -2.9% | 10.20 | 9.53 | -6.5% | 8.18 | 8.55 | 3.90 | 3.17 | 10.30 | 10.12 | -1.8% |
| ghost-light/account-confirm-typed | 6.20 | 6.22 | +0.3% | 6.68 | 6.03 | -9.8% | 5.00 | 4.68 | 3.03 | 3.06 | 6.20 | 6.42 | +3.6% |
| ghost-light/account-create | 6.61 | 5.65 | -14.6% | 6.37 | 6.50 | +2.2% | 4.82 | 5.21 | 2.84 | 2.46 | 6.73 | 4.57 | -32.1% |
| ghost-light/account-devices | 5.26 | 4.68 | -11.2% | 5.76 | 5.61 | -2.6% | 4.83 | 4.12 | 3.10 | 3.42 | 5.26 | 4.65 | -11.8% |
| ghost-light/account-done | 2.39 | 3.12 | +30.8% | 2.62 | 3.93 | +49.9% | 2.03 | 3.17 | 1.58 | 1.51 | 2.39 | 3.10 | +29.9% |
| ghost-light/account-me | 10.08 | 11.09 | +10.1% | 7.66 | 10.31 | +34.6% | 5.06 | 6.34 | 1.37 | 1.98 | 10.19 | 11.44 | +12.3% |
| ghost-light/account-me-signed-in | 10.21 | 10.75 | +5.3% | 7.04 | 8.39 | +19.3% | 4.14 | 5.26 | 1.35 | 1.36 | 10.54 | 11.57 | +9.9% |
| ghost-light/account-show-words | 2.87 | 2.85 | -0.7% | 3.11 | 4.49 | +44.5% | 2.38 | 3.26 | 1.25 | 2.61 | 2.87 | 2.83 | -1.3% |
| ghost-light/account-signin | 5.24 | 4.15 | -20.8% | 5.88 | 6.09 | +3.6% | 4.86 | 5.10 | 1.96 | 1.93 | 5.24 | 4.15 | -20.8% |
| ghost-light/account-signin-code | 3.13 | 3.16 | +1.1% | 3.13 | 3.16 | +1.0% | 2.14 | 2.18 | 1.30 | 1.28 | 3.12 | 3.15 | +1.2% |
| ghost-light/account-signin-waiting | 2.77 | 2.82 | +1.8% | 2.77 | 2.77 | +0.1% | 1.98 | 1.95 | 1.70 | 1.75 | 2.77 | 2.83 | +2.2% |
| ghost-light/account-signin-words | 3.66 | 3.55 | -3.2% | 3.66 | 3.43 | -6.4% | 2.90 | 2.58 | 1.51 | 1.51 | 3.86 | 3.96 | +2.5% |
| ghost-light/account-words | 7.58 | 7.21 | -4.9% | 5.47 | 7.39 | +35.1% | 4.59 | 5.14 | 2.33 | 3.91 | 7.68 | 7.12 | -7.3% |
| ghost-light/archived-wide | 19.05 | 18.57 | -2.5% | 19.44 | 18.92 | -2.7% | 9.53 | 8.68 | 2.18 | 2.08 | 18.97 | 17.57 | -7.4% |
| ghost-light/circle | 2.07 | 2.09 | +1.4% | 2.07 | 2.01 | -2.8% | 1.76 | 1.76 | 0.81 | 0.68 | 2.08 | 2.18 | +4.9% |
| ghost-light/circle-arrange | 2.19 | 1.98 | -9.6% | 2.20 | 1.91 | -13.0% | 2.04 | 1.78 | 0.93 | 0.80 | 2.19 | 2.02 | -7.8% |
| ghost-light/circle-dock | 14.60 | 12.96 | -11.3% | 13.42 | 14.74 | +9.9% | 6.98 | 7.64 | 1.88 | 2.18 | 17.96 | 12.96 | -27.9% |
| ghost-light/circle-dock-wide | 33.59 | 33.75 | +0.5% | 26.90 | 31.47 | +17.0% | 11.57 | 17.09 | 1.80 | 2.05 | 34.23 | 35.01 | +2.3% |
| ghost-light/circle-invite | 11.23 | 3.09 | -72.5% | 11.92 | 4.27 | -64.2% | 9.99 | 3.85 | 5.39 | 3.51 | 11.23 | 3.09 | -72.5% |
| ghost-light/circle-invite-banner | 12.83 | 9.94 | -22.5% | 12.18 | 9.57 | -21.4% | 6.48 | 5.14 | 2.23 | 1.76 | 12.99 | 10.47 | -19.4% |
| ghost-light/circle-invites-tab | 13.06 | 12.76 | -2.4% | 12.07 | 12.99 | +7.6% | 8.24 | 7.41 | 1.99 | 1.85 | 13.76 | 12.67 | -7.9% |
| ghost-light/circle-list | 3.79 | 5.67 | +49.6% | 4.65 | 6.20 | +33.3% | 3.79 | 5.29 | 1.19 | 1.76 | 3.79 | 5.66 | +49.4% |
| ghost-light/circle-list-wide | 5.92 | 4.50 | -24.0% | 7.72 | 4.07 | -47.2% | 6.28 | 3.54 | 2.70 | 1.49 | 5.54 | 5.32 | -3.8% |
| ghost-light/circle-members | 2.53 | 3.42 | +35.0% | 2.64 | 3.39 | +28.4% | 2.40 | 3.15 | 1.38 | 1.47 | 2.43 | 3.46 | +42.0% |
| ghost-light/circle-settings | 15.19 | 12.75 | -16.1% | 14.26 | 13.39 | -6.1% | 4.55 | 5.07 | 4.80 | 3.27 | 16.12 | 12.50 | -22.5% |
| ghost-light/circle-space-new | 7.45 | 9.59 | +28.6% | 6.00 | 9.76 | +62.7% | 4.85 | 8.25 | 2.10 | 2.19 | 8.14 | 9.26 | +13.7% |
| ghost-light/circle-space-new-wide | 9.58 | 8.38 | -12.5% | 9.96 | 10.52 | +5.6% | 8.08 | 8.74 | 2.29 | 2.78 | 9.44 | 6.69 | -29.2% |
| ghost-light/circle-wide | 27.49 | 26.97 | -1.9% | 31.10 | 26.97 | -13.3% | 14.59 | 10.38 | 1.78 | 1.56 | 27.04 | 26.82 | -0.8% |
| ghost-light/circles-tab | 10.62 | 10.73 | +1.0% | 10.43 | 10.24 | -1.8% | 8.09 | 6.89 | 1.36 | 1.33 | 11.46 | 10.73 | -6.3% |
| ghost-light/circles-tab-wide | 16.45 | 18.68 | +13.6% | 16.64 | 17.19 | +3.3% | 10.32 | 10.44 | 2.68 | 2.84 | 15.66 | 19.50 | +24.5% |
| ghost-light/contacts | 8.91 | 6.42 | -28.0% | 8.88 | 6.70 | -24.6% | 5.49 | 4.36 | 2.13 | 1.47 | 8.91 | 6.36 | -28.6% |
| ghost-light/contacts-friends | 12.35 | 6.99 | -43.4% | 13.06 | 7.21 | -44.8% | 7.78 | 4.28 | 2.94 | 1.64 | 11.03 | 6.99 | -36.7% |
| ghost-light/conversations | 19.55 | 20.22 | +3.5% | 19.91 | 19.94 | +0.2% | 12.34 | 11.89 | 2.37 | 2.63 | 19.55 | 20.70 | +5.9% |
| ghost-light/conversations-narrow | 10.25 | 11.23 | +9.5% | 10.28 | 11.12 | +8.1% | 5.68 | 5.53 | 1.53 | 1.58 | 10.16 | 12.11 | +19.2% |
| ghost-light/files | 9.64 | 8.36 | -13.2% | 7.68 | 9.30 | +21.2% | 7.09 | 2.28 | 1.82 | 1.48 | 9.81 | 7.35 | -25.1% |
| ghost-light/files-activity | 12.34 | 12.80 | +3.7% | 12.60 | 11.62 | -7.8% | 11.64 | 2.47 | 2.21 | 2.14 | 12.05 | 13.81 | +14.6% |
| ghost-light/files-activity-wide | 7.97 | 9.88 | +24.1% | 8.00 | 10.53 | +31.7% | 7.23 | 2.74 | 1.94 | 1.67 | 7.81 | 9.88 | +26.6% |
| ghost-light/files-drop-hint | 29.32 | 26.32 | -10.2% | 30.36 | 25.61 | -15.7% | 18.75 | 15.46 | 3.12 | 3.34 | 28.56 | 27.50 | -3.7% |
| ghost-light/files-empty | 6.68 | 5.08 | -23.8% | 6.53 | 5.00 | -23.4% | 5.49 | 2.25 | 2.67 | 1.71 | 6.68 | 5.52 | -17.2% |
| ghost-light/files-grid | 9.22 | 11.42 | +23.8% | 11.93 | 10.88 | -8.8% | 9.30 | 2.03 | 1.86 | 1.38 | 8.18 | 11.42 | +39.7% |
| ghost-light/files-grid-wide | 15.01 | 15.65 | +4.3% | 15.17 | 13.29 | -12.4% | 12.36 | 2.70 | 2.41 | 1.83 | 15.01 | 16.64 | +10.9% |
| ghost-light/files-preview | 3.42 | 2.86 | -16.4% | 3.83 | 3.17 | -17.3% | 3.12 | 2.65 | 2.07 | 2.02 | 3.28 | 2.76 | -15.7% |
| ghost-light/files-preview-pdf | 2.53 | 1.92 | -24.0% | 3.78 | 2.96 | -21.6% | 3.41 | 2.69 | 0.83 | 1.26 | 2.53 | 1.92 | -24.0% |
| ghost-light/files-share-in | 13.34 | 18.07 | +35.5% | 13.24 | 18.51 | +39.8% | 7.58 | 9.44 | 1.86 | 2.60 | 13.49 | 18.05 | +33.8% |
| ghost-light/files-uploading | 12.77 | 8.65 | -32.2% | 13.88 | 6.88 | -50.4% | 13.29 | 2.75 | 2.48 | 1.30 | 12.40 | 11.38 | -8.3% |
| ghost-light/files-wide | 5.54 | 5.92 | +6.9% | 5.54 | 5.70 | +2.9% | 5.14 | 1.91 | 1.50 | 1.14 | 5.51 | 5.98 | +8.4% |
| ghost-light/frame-wide | 25.74 | 26.70 | +3.7% | 22.48 | 20.29 | -9.8% | 11.83 | 9.93 | 2.45 | 2.73 | 28.51 | 27.54 | -3.4% |
| ghost-light/group | 12.29 | 10.88 | -11.5% | 11.02 | 11.59 | +5.2% | 4.21 | 5.35 | 2.17 | 1.76 | 12.29 | 10.88 | -11.5% |
| ghost-light/group-narrow | 13.27 | 9.75 | -26.5% | 12.27 | 10.66 | -13.1% | 4.84 | 4.79 | 2.03 | 1.49 | 13.48 | 9.75 | -27.6% |
| ghost-light/group-wide | 15.02 | 12.10 | -19.5% | 13.85 | 9.07 | -34.6% | 6.16 | 3.92 | 2.29 | 1.52 | 16.20 | 13.22 | -18.4% |
| ghost-light/inbox | 6.39 | 5.19 | -18.8% | 6.00 | 7.40 | +23.3% | 5.13 | 6.04 | 1.66 | 1.97 | 6.39 | 5.01 | -21.5% |
| ghost-light/inbox-scrolled | 11.00 | 11.35 | +3.2% | 12.64 | 10.86 | -14.1% | 11.43 | 9.86 | 1.48 | 1.31 | 11.00 | 12.82 | +16.5% |
| ghost-light/market-review-item | 11.21 | 5.23 | -53.4% | 11.31 | 5.93 | -47.6% | 8.10 | 2.48 | 1.10 | 1.20 | 11.11 | 5.23 | -53.0% |
| ghost-light/marketplace | 12.68 | 11.18 | -11.8% | 12.95 | 14.17 | +9.4% | 12.30 | 13.42 | 2.07 | 1.96 | 12.68 | 11.18 | -11.8% |
| ghost-light/new-circle | 7.14 | 6.24 | -12.6% | 8.38 | 7.57 | -9.7% | 6.20 | 4.59 | 1.60 | 1.53 | 7.14 | 6.07 | -14.9% |
| ghost-light/new-circle-wide | 7.66 | 7.56 | -1.2% | 7.11 | 7.11 | -0.1% | 5.00 | 5.00 | 1.71 | 1.66 | 7.66 | 7.67 | +0.1% |
| ghost-light/plugin-detail | 16.53 | 17.34 | +4.9% | 14.42 | 15.14 | +5.0% | 11.16 | 11.23 | 1.48 | 1.70 | 16.92 | 20.57 | +21.6% |
| ghost-light/plugin-detail-dev | 12.74 | 12.74 | -0.0% | 12.63 | 12.71 | +0.6% | 9.60 | 9.56 | 2.04 | 2.00 | 12.74 | 12.74 | -0.0% |
| ghost-light/plugin-detail-listing | 12.64 | 13.72 | +8.6% | 12.21 | 13.69 | +12.1% | 9.13 | 10.34 | 1.78 | 1.87 | 12.64 | 13.72 | +8.6% |
| ghost-light/plugin-detail-spam | 23.49 | 22.49 | -4.3% | 23.15 | 21.49 | -7.2% | 14.54 | 12.94 | 1.59 | 1.47 | 24.04 | 23.85 | -0.8% |
| ghost-light/plugin-submit | 13.47 | 9.01 | -33.2% | 14.16 | 9.05 | -36.1% | 11.99 | 6.93 | 1.37 | 1.62 | 13.47 | 9.00 | -33.2% |
| ghost-light/plugins | 10.77 | 14.88 | +38.1% | 13.71 | 14.90 | +8.7% | 13.03 | 14.40 | 2.06 | 1.63 | 10.77 | 14.88 | +38.1% |
| ghost-light/plugins-desktop | 22.36 | 22.56 | +0.9% | 24.50 | 22.67 | -7.5% | 22.69 | 20.72 | 1.72 | 1.80 | 22.36 | 22.21 | -0.7% |
| ghost-light/settings | 5.08 | 6.84 | +34.6% | 8.39 | 6.75 | -19.5% | 6.86 | 5.28 | 1.74 | 2.23 | 5.01 | 6.93 | +38.3% |
| ghost-light/settings-appearance | 14.21 | 11.24 | -20.9% | 16.34 | 11.95 | -26.9% | 9.41 | 6.27 | 2.55 | 1.91 | 12.26 | 11.24 | -8.3% |
| ghost-light/settings-side-wide | 17.37 | 20.04 | +15.4% | 17.77 | 19.46 | +9.5% | 6.97 | 7.16 | 2.66 | 2.46 | 17.27 | 20.04 | +16.1% |
| ghost-light/space | 5.56 | 5.59 | +0.5% | 4.89 | 6.54 | +33.8% | 3.58 | 4.55 | 1.81 | 2.12 | 6.40 | 5.42 | -15.3% |
| ghost-light/space-members | 3.52 | 3.93 | +11.7% | 2.73 | 3.59 | +31.2% | 2.40 | 3.27 | 1.75 | 2.14 | 3.53 | 4.66 | +32.2% |
| ghost-light/space-room | 10.76 | 10.77 | +0.1% | 9.87 | 10.77 | +9.1% | 6.89 | 8.44 | 2.05 | 1.91 | 10.76 | 10.91 | +1.4% |
| ghost-light/space-room-wide | 11.36 | 11.10 | -2.3% | 11.77 | 11.29 | -4.1% | 8.21 | 8.48 | 2.50 | 1.97 | 10.92 | 11.04 | +1.1% |
| ghost-light/space-scrolled | 17.28 | 18.14 | +5.0% | 22.32 | 16.58 | -25.7% | 18.72 | 14.02 | 1.41 | 1.38 | 14.37 | 18.14 | +26.3% |
| ghost-light/space-text-about | 9.98 | 9.83 | -1.5% | 9.69 | 9.82 | +1.4% | 7.42 | 7.57 | 2.12 | 2.17 | 9.98 | 9.98 | +0.0% |
| ghost-light/thread | 12.68 | 9.27 | -26.9% | 10.79 | 10.82 | +0.3% | 5.03 | 4.69 | 2.52 | 2.32 | 13.32 | 8.87 | -33.4% |
| ghost-light/thread-narrow | 7.43 | 7.00 | -5.8% | 9.42 | 7.26 | -22.9% | 3.62 | 2.63 | 1.63 | 1.15 | 7.43 | 7.00 | -5.8% |
| ghost-light/thread-scrolled | 16.20 | 15.90 | -1.8% | 17.09 | 17.39 | +1.8% | 5.66 | 5.25 | 1.99 | 2.43 | 13.51 | 15.78 | +16.8% |
| ghost-light/thread-scrolled-360 | 15.36 | 16.81 | +9.5% | 15.39 | 16.37 | +6.4% | 5.36 | 4.86 | 1.48 | 1.88 | 14.94 | 16.98 | +13.6% |
| ghost-light/thread-scrolled-wide | 16.78 | 11.05 | -34.1% | 17.48 | 11.20 | -36.0% | 5.09 | 3.05 | 1.64 | 1.37 | 15.92 | 11.02 | -30.8% |
| ghost-light/translate-settings | 10.06 | 9.32 | -7.3% | 9.32 | 7.24 | -22.3% | 4.25 | 3.52 | 1.44 | 0.83 | 10.40 | 9.41 | -9.5% |
| ghost-light/translated | 8.96 | 9.63 | +7.5% | 10.81 | 10.70 | -1.0% | 4.27 | 3.96 | 2.81 | 2.69 | 8.96 | 9.63 | +7.5% |
| ghost-light/translated-inbox | 6.28 | 5.72 | -9.0% | 6.87 | 5.82 | -15.3% | 4.46 | 4.06 | 2.07 | 1.63 | 6.28 | 5.26 | -16.2% |
| phone-rtl/add-friend | 4.10 | 4.21 | +2.6% | 3.98 | 4.10 | +3.0% | 2.58 | 2.90 | 2.16 | 1.97 | 4.10 | 4.26 | +4.0% |
| phone-rtl/call-7 | 5.94 | 7.13 | +20.1% | 6.47 | 6.08 | -6.1% | 5.56 | 5.30 | 6.43 | 6.30 | 5.93 | 7.22 | +21.7% |
| phone-rtl/chat | 8.34 | 6.42 | -23.1% | 8.50 | 7.01 | -17.6% | 7.28 | 6.36 | 3.27 | 1.92 | 8.27 | 5.83 | -29.4% |
| phone-rtl/circle | 13.10 | 13.25 | +1.1% | 12.74 | 13.26 | +4.1% | 9.41 | 10.00 | 2.70 | 2.22 | 13.16 | 12.53 | -4.7% |
| phone-rtl/compose | 8.30 | 8.10 | -2.5% | 6.83 | 8.27 | +21.0% | 5.73 | 7.04 | 1.46 | 1.92 | 8.64 | 7.86 | -9.0% |
| phone-rtl/contacts | 10.70 | 9.63 | -10.0% | 12.72 | 9.63 | -24.3% | 9.74 | 7.91 | 2.20 | 1.89 | 10.31 | 10.07 | -2.4% |
| phone-rtl/emoji | 14.34 | 16.03 | +11.8% | 15.03 | 15.38 | +2.3% | 14.22 | 14.58 | 2.15 | 2.28 | 13.42 | 17.72 | +32.0% |
| phone-rtl/files-1000 | 7.96 | 8.20 | +2.9% | 7.48 | 7.64 | +2.1% | 7.16 | 7.25 | 2.11 | 2.10 | 8.79 | 9.35 | +6.3% |
| phone-rtl/group | 2.50 | 1.75 | -29.8% | 3.20 | 1.42 | -55.8% | 2.63 | 1.21 | 1.83 | 1.12 | 2.19 | 2.12 | -3.3% |
| phone-rtl/home-8-unread | 18.72 | 18.51 | -1.1% | 21.21 | 18.98 | -10.5% | 3.68 | 3.25 | 2.69 | 2.45 | 18.60 | 17.92 | -3.6% |
| phone-rtl/settings/about-app | 6.50 | 5.50 | -15.5% | 6.50 | 6.40 | -1.5% | 4.37 | 4.61 | 1.42 | 1.55 | 6.50 | 4.39 | -32.4% |
| phone-rtl/settings/alerts | 11.59 | 11.81 | +1.9% | 12.40 | 12.46 | +0.5% | 6.32 | 5.80 | 1.16 | 1.47 | 10.48 | 6.81 | -35.0% |
| phone-rtl/settings/conversations | 15.22 | 13.62 | -10.5% | 16.36 | 11.35 | -30.6% | 6.85 | 6.33 | 2.08 | 1.24 | 14.28 | 14.00 | -1.9% |
| phone-rtl/settings/devices | 7.03 | 6.55 | -6.7% | 5.96 | 3.96 | -33.6% | 3.65 | 2.45 | 1.35 | 0.96 | 7.04 | 6.76 | -3.9% |
| phone-rtl/settings/look | 14.01 | 10.57 | -24.6% | 14.39 | 8.11 | -43.7% | 7.57 | 3.83 | 2.26 | 1.88 | 13.36 | 13.52 | +1.2% |
| phone-rtl/settings/network | 7.49 | 6.38 | -14.8% | 8.13 | 6.51 | -19.9% | 4.56 | 4.42 | 4.41 | 3.11 | 7.18 | 5.99 | -16.6% |
| phone-rtl/settings/plugins | 16.27 | 15.46 | -5.0% | 12.79 | 16.42 | +28.4% | 12.24 | 15.98 | 2.13 | 2.40 | 16.43 | 11.28 | -31.3% |
| phone-rtl/settings/presence | 3.71 | 3.01 | -18.8% | 3.23 | 2.29 | -29.2% | 2.88 | 2.04 | 1.47 | 1.20 | 3.81 | 3.70 | -3.0% |
| phone-rtl/settings/security | 10.14 | 10.32 | +1.7% | 12.63 | 11.64 | -7.8% | 6.64 | 5.32 | 1.84 | 1.22 | 8.71 | 10.32 | +18.5% |
| phone-rtl/settings/storage | 3.73 | 4.46 | +19.8% | 3.70 | 4.59 | +24.1% | 2.63 | 2.99 | 1.25 | 1.81 | 3.73 | 4.12 | +10.5% |
| phone-rtl/settings/voice | 11.07 | 11.04 | -0.3% | 11.13 | 12.41 | +11.4% | 8.14 | 9.14 | 1.48 | 1.51 | 11.07 | 7.68 | -30.6% |
| phone-rtl/settings/you | 7.86 | 8.53 | +8.6% | 8.77 | 3.59 | -59.1% | 5.29 | 2.20 | 1.35 | 0.73 | 7.43 | 8.72 | +17.4% |

Only the current version has Work apps. The following fixtures are excluded from every comparison above.

| Fixture | Short UI | First | Raster | Long UI |
| --- | ---: | ---: | ---: | ---: |
| desktop/settings/work-apps | 11.87 | 8.22 | 2.60 | 11.90 |
| phone-rtl/settings/work-apps | 11.49 | 8.19 | 1.30 | 10.66 |

## Follow-up on 30 screens

I chose 30 fixtures from an initial comparison, including possible regressions, the account pages, Home and some comparison screens. Neither light-theme Contacts fixture was in this set. The runner visited only these 30 screens, with two warm-ups and ten measurements per order. The table shows median and p90 UI time across the three frames, in milliseconds. The two order columns give the difference in median UI time. A negative value means the current build took less time. These additional 600 visits per version do not change the overall numbers.

| Screen | Old | Current | Change | Forward Δ | Reverse Δ | Old p90 | New p90 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| ghost-light/files-grid | 6.84 | 8.80 | +28.7% | +0.63 | +3.87 | 15.49 | 17.90 |
| phone-rtl/home-8-unread | 14.80 | 16.23 | +9.7% | +0.77 | +1.70 | 23.58 | 25.23 |
| desktop/add-friend | 2.91 | 4.17 | +43.2% | +0.94 | +1.15 | 4.61 | 4.46 |
| ghost-light/account-me | 9.43 | 10.42 | +10.5% | -0.27 | +1.61 | 12.21 | 12.05 |
| ghost-light/circles-tab-wide | 14.93 | 15.62 | +4.6% | -0.69 | -0.96 | 28.39 | 25.95 |
| desktop/settings/you | 9.21 | 9.40 | +2.0% | +1.10 | -0.36 | 10.79 | 10.70 |
| ghost-light/inbox | 8.24 | 8.36 | +1.4% | -2.55 | +1.45 | 10.00 | 10.25 |
| ghost-light/files-wide | 5.94 | 5.97 | +0.5% | -0.23 | +3.43 | 10.35 | 10.11 |
| ghost-light/files-empty | 5.80 | 5.80 | -0.1% | +1.12 | +0.90 | 7.48 | 8.58 |
| phone-rtl/files-1000 | 7.03 | 7.00 | -0.4% | +0.50 | -0.76 | 9.79 | 8.48 |
| desktop/settings/presence | 3.43 | 3.38 | -1.5% | +0.45 | -0.07 | 3.71 | 4.12 |
| desktop/settings/conversations | 15.74 | 15.47 | -1.7% | +0.74 | -0.72 | 18.31 | 18.28 |
| desktop/chat | 7.75 | 7.44 | -4.0% | -2.79 | +0.61 | 8.67 | 8.88 |
| ghost-light/thread | 12.77 | 12.44 | -2.6% | -2.03 | +1.28 | 16.14 | 14.61 |
| ghost-light/settings-side-wide | 21.86 | 21.46 | -1.8% | +2.60 | +0.78 | 34.51 | 32.42 |
| ghost-light/circle-space-new | 10.53 | 9.91 | -5.8% | -0.56 | -0.87 | 11.46 | 11.06 |
| ghost-light/conversations-narrow | 12.28 | 11.63 | -5.3% | -2.73 | -1.72 | 18.69 | 20.52 |
| ghost-light/group | 15.16 | 14.34 | -5.4% | -0.14 | -2.29 | 16.38 | 16.91 |
| ghost-light/thread-scrolled | 9.38 | 8.56 | -8.7% | -2.58 | -0.40 | 15.98 | 13.10 |
| ghost-light/account-words | 8.37 | 7.44 | -11.1% | -1.95 | -1.30 | 10.19 | 9.45 |
| ghost-light/account-me-signed-in | 11.07 | 10.07 | -9.0% | -0.78 | -1.31 | 12.53 | 12.10 |
| phone-rtl/circle | 12.91 | 11.87 | -8.1% | -2.10 | -1.04 | 20.12 | 18.47 |
| desktop/files-1000 | 12.98 | 11.65 | -10.2% | -0.54 | -1.51 | 18.19 | 13.20 |
| phone-rtl/settings/voice | 9.57 | 8.04 | -15.9% | -3.30 | +1.84 | 12.55 | 12.07 |
| desktop/home-8-unread | 19.43 | 17.75 | -8.6% | -7.69 | +1.05 | 25.05 | 24.47 |
| ghost-light/space | 8.77 | 7.00 | -20.2% | +0.87 | -1.60 | 11.11 | 11.75 |
| ghost-light/files-activity-wide | 14.11 | 12.04 | -14.7% | -1.35 | +0.50 | 18.73 | 17.29 |
| desktop/settings/about-app | 6.96 | 4.41 | -36.6% | -1.00 | -3.69 | 8.01 | 6.77 |
| phone-rtl/settings/plugins | 19.60 | 16.46 | -16.1% | -6.18 | +4.29 | 21.93 | 22.85 |
| desktop/contacts | 10.07 | 6.86 | -31.9% | -2.42 | -0.64 | 12.30 | 10.42 |

## Back-to-back check on ten screens

Four screens were slower by at least 5% and 0.25 ms in both short runs and had no separate follow-up. I included those four, the three largest slowdowns from the 30-screen check, both account states and desktop Contacts. I ran the two versions back-to-back in each order. The older version ran first in the forward order and last in the reverse order. Each version had two warm-ups and 12 measured visits per screen in each order. This adds 240 visits per version, separate from the overall comparison. The numbers are UI milliseconds over three frames. Both deltas compare the current median with 0.16.6.

| Screen | Old | Current | Change | Forward Δ | Reverse Δ | Old p90 | New p90 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| desktop/settings/alerts | 11.98 | 13.27 | +10.8% | +1.58 | +0.61 | 14.68 | 14.43 |
| ghost-light/files-grid | 6.82 | 7.48 | +9.7% | +0.68 | +0.78 | 9.62 | 8.30 |
| ghost-light/account-me | 3.91 | 4.45 | +13.9% | +0.28 | -0.50 | 7.94 | 7.10 |
| desktop/add-friend | 3.91 | 3.80 | -3.0% | -0.30 | -0.00 | 4.14 | 3.99 |
| desktop/group | 3.04 | 2.74 | -10.0% | -0.34 | +0.02 | 3.34 | 3.24 |
| ghost-light/plugins-desktop | 22.71 | 22.37 | -1.5% | +3.06 | -1.30 | 37.64 | 35.37 |
| ghost-light/account-me-signed-in | 4.38 | 3.95 | -9.9% | -0.27 | -0.47 | 6.82 | 5.18 |
| desktop/contacts | 9.72 | 8.44 | -13.2% | +0.35 | -1.73 | 11.50 | 9.43 |
| ghost-light/circle-dock-wide | 29.09 | 27.77 | -4.6% | -0.31 | -4.16 | 37.90 | 35.70 |
| phone-rtl/home-8-unread | 11.79 | 9.95 | -15.6% | -0.51 | -2.16 | 24.65 | 23.01 |
