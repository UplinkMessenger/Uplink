# Four slower screens and the account-page pauses

This follow-up covers the four screens that crossed the local median threshold in both orders in the [first comparison](ui-performance-and-coverage.md). The starting point was `a7822fe06` with core `bf93e2c`. No core or binding changes were needed in this pass.

## What paused

The two earlier account-page p90 values were 635.10 ms in normal order and 447.03 ms in shuffled order. In isolation, 75 timed visits to each account state had a maximum of 22.3 ms signed out and 32.9 ms signed in.

I recorded mount intervals against the Dart VM garbage collection timeline in a separate run. This time the largest stalls fell on other screens. Of an 802.8 ms file sharing mount, 750.1 ms were inside `CollectOldGeneration`. Of a 1,605.3 ms translation settings mount, 1,585.2 ms were inside it. The original account outliers had no attached VM trace, so their attribution to the same process-wide pauses is an inference.

The VM's retaining paths led through `TestDefaultBinaryMessenger._pendingMessages` and callbacks in expired `FakeAsync` zones to entire widget trees. A platform call can return after the test clock that sent it has stopped. The callbacks that remove the future from the messenger then never run. The next test inherits the memory cost. The benchmark now supplies the runner's normal missing-plugin reply on the sending clock for three otherwise unhandled channels, `flutter/processtext`, `ghost_desktop/system` and `ghost_desktop/drop`. Explicit fixture handlers take precedence. This change only affects tests. It preserves the timed frames, warmups and assertions. No samples were dropped or forced collections inserted between visits.

| Shuffled diagnostic run | Before | After channel fix |
|---|---:|---:|
| Timed phone mounts over 180 ms out of 1,200 | 8 | 0 |
| Maximum timed phone mount | 1,605.3 ms | 124.6 ms |
| Peak sampled process RSS | 7,773 MiB | 1,650 MiB |
| WidgetsApp instances after end-of-run collection | 1,745 | 4 |
| StatefulElement instances after end-of-run collection | 978,011 | 10,402 |

Each diagnostic run logged all 2,560 mounts including warmups. These two profiles bracket changes to the screens too. In a separate control I ran the same app and one pass of 80 fixtures, four mounts apiece. The only change was how the three unhandled channels replied. There were 509 outstanding calls on those channels without the fix, and zero with it. After collection, retained WidgetsApp instances fell from 217 to two and StatefulElement instances from 109,065 to 1,020. Other setup and engine messages were outside that check.

## What changed on screen

- The invite picker keeps the search field and controls mounted, prepares phone contacts once and rechecks friend identity on send. A circle or space can reuse its own QR matrix while the full invite link is unchanged. The drawing can be replayed at the same size. A changed link forces a new matrix. A short static list does not need separate repaint layers per row. Longer lists and live chats retain those layers. A fast empty contact result no longer rebuilds an already populated list.
- Both Circles tabs avoid a shell-wide rebuild to record the first invitation decision. The navigation no longer computes unread counts to find its height. The Mac dock combines simultaneous badge changes. Local transfer inbox watches use the device core without starting the account and relay services. An actual transfer still attaches those services.
- The room resolves chat permissions together for each render and again for each send. Message rows share work on authors, available actions and reaction controls. Only display colours are cached by roster and role. Permissions are rechecked on user actions.
- In a CPU trace of 100 room visits, 53 of 1,250 samples during the measured mounts included `AppCore.of`. The call originated in the translation store while drawing incoming text. Text rules now use the local device core directly. Switching devices still clears previous text.
- Two invite fixtures now clear the temporary circle signer during teardown, matching other fixtures that set it.

## Comparing the screens the app opens

The 0.16.6 benchmark mounted `CircleInviteSheet`. That version's [invite action](https://github.com/UplinkMessenger/Uplink/blob/b8ed1e536/lib/ui/circles/circle_invite.dart#L37-L45) already called `showCircleInvitePeople`, which builds [InvitePeopleSheet](https://github.com/UplinkMessenger/Uplink/blob/b8ed1e536/lib/ui/people/invite_people.dart#L177-L204). The current fixture exercises that same picker. In a separate test of the real picker, the median fell from 15.27 to 8.43 ms and p90 from 22.65 to 13.36 ms over 150 visits per version.

For a second check I ran all five screens in 0.16.6, revised, revised, 0.16.6 order, with 45 measured mounts per screen in each process. I filtered the fixture list to the five names below and ran 45 rounds with the benchmark channel answers on each checkout. In the temporary baseline checkout I replaced only the circle-invite fixture with the call to InvitePeopleSheet from the revised fixture. It used that release's own picker with the same circle, two friends, empty phone book and visible QR code. The test checked the search field, editable control, QR view, QR toggle and a friend after each mount. It also checked HangoutScreen in the room. Each cell lists median and p90 in milliseconds, with 90 measured visits per version. This smaller set is a diagnostic and is separate from the full runs.

| Screen | 0.16.6 | Revised | Median change |
|---|---:|---:|---:|
| circle-invite | 13.56 / 21.20 | 7.12 / 11.68 | -47.5% |
| circles-tab | 24.28 / 34.74 | 28.75 / 40.38 | +18.4% |
| circle-invites-tab | 27.89 / 42.49 | 32.43 / 43.17 | +16.3% |
| space-room | 13.35 / 20.22 | 15.73 / 19.76 | +17.9% |
| account-me | 10.73 / 14.36 | 12.70 / 15.55 | +18.3% |

In a separate run alternating the picker changes in one process, I kept QR drawing reuse and the lighter short list. With both changes, 71 of 100 paired visits were quicker. The median saving across all pairs was 0.22 ms. The unpaired p90 was slightly higher with both changes, 8.80 ms versus 8.28 ms. Reopening an invite with a new link or a new size still repaints it, verified pixel for pixel.

## Full benchmark with each release's original screen choices

I ran Flutter 3.47.6 on one Mac, one process at a time, with coverage and profiling disabled for timing. Each checkout used its own fixtures and pinned dependencies. For 0.16.6 (`b8ed1e536`) I applied the same test-only channel answers to its benchmark in a temporary checkout. The historical invite fixture omits the search field, so its timings answer a different question from the matched picker experiment above.

Each cell below gives the median and p90 in milliseconds, across 45 timed mounts per version. These are raw widget-test results. They establish how long the first three frames took in the benchmark. Measuring an installed app on a phone or desktop would be necessary to attribute a real-device stall.

| Screen | 0.16.6 | Revised | Slowest revised visit |
|---|---:|---:|---:|
| circle-invite | 4.89 / 7.55 | 6.47 / 13.12 | 36.12 |
| circles-tab | 22.65 / 27.95 | 25.59 / 31.12 | 32.47 |
| circle-invites-tab | 24.12 / 30.91 | 28.94 / 33.70 | 44.70 |
| space-room | 11.15 / 14.98 | 13.63 / 16.52 | 46.78 |
| account-me | 9.52 / 11.66 | 11.78 / 17.20 | 45.41 |
| account-me-signed-in | 11.28 / 13.21 | 13.11 / 15.17 | 25.59 |

The [repository comparator](../../tool/perf/compare.dart) checks both the absolute and relative change, then requires a repeated flag in at least two blocks and a pooled slowdown. I used `--blocks` locally. The CI job also runs the two checkouts in reversed order. The overall comparison failed. Among the five investigated screens, only the mismatched picker was flagged. The account page had no visit over 46 ms in the final three full runs. The wider run also flagged 16 additional screens. These alerts include run-to-run variability, especially for p90. The full runs were serial and the baseline processes ran earlier. Only five flags appeared in the previous three-block run before the last picker-only adjustments. Most of the additional alerts involve unrelated screens. They need independent verification.

<details>
<summary>All repeated flags from the final full comparison</summary>

| Screen | Revised median | Prior median | Revised p90 | Prior p90 | Alerts |
|---|---:|---:|---:|---:|---|
| desktop/add-friend | 4.11 | 3.44 | 7.03 | 4.85 | slower (median 1/3, p90 2/3) |
| desktop/contacts | 11.52 | 10.82 | 24.65 | 13.14 | slower (median 1/3, p90 2/3) |
| desktop/emoji | 21.25 | 18.84 | 31.27 | 21.14 | slower (median 1/3, p90 2/3) |
| desktop/home-8-unread | 23.45 | 19.80 | 39.70 | 21.77 | slower (median 1/3, p90 2/3) |
| desktop/settings/about-app | 6.50 | 4.50 | 12.74 | 6.29 | slower (median 2/3, p90 2/3) |
| desktop/settings/alerts | 16.98 | 12.48 | 27.02 | 14.45 | slower (median 2/3, p90 1/3) |
| desktop/settings/conversations | 18.42 | 13.31 | 24.01 | 15.60 | slower (median 2/3, p90 2/3) |
| desktop/settings/devices | 7.33 | 5.03 | 10.47 | 6.80 | slower (median 2/3, p90 1/3) |
| desktop/settings/look | 20.82 | 15.02 | 39.72 | 17.78 | slower (median 2/3, p90 2/3) |
| desktop/settings/security | 14.77 | 10.83 | 36.65 | 11.97 | slower (median 3/3, p90 3/3) |
| desktop/settings/storage | 5.25 | 3.42 | 8.58 | 5.16 | slower (median 3/3, p90 2/3) |
| desktop/settings/voice | 17.96 | 14.12 | 33.15 | 16.14 | slower (median 2/3, p90 1/3) |
| desktop/settings/you | 8.16 | 6.71 | 13.72 | 9.71 | slower (median 2/3, p90 0/3) |
| ghost-light/circle-invite | 6.47 | 4.89 | 13.12 | 7.55 | slower (median 2/3, p90 2/3) |
| ghost-light/files-share-in | 31.72 | 27.38 | 65.91 | 33.00 | slower (median 1/3, p90 2/3) |
| ghost-light/space-text-about | 11.56 | 9.45 | 15.05 | 13.54 | slower (median 2/3, p90 1/3) |
| phone-rtl/settings/alerts | 14.93 | 12.42 | 18.60 | 14.90 | slower (median 2/3, p90 1/3) |

</details>

### What changed since the first comparison

The earlier runs used the original test runner and include its garbage collection pauses. For those two matching orders, each cell gives median and p90 for 15 measured visits in milliseconds. The changes include both app improvements and the correction to the test harness.

| Screen | Normal before | Normal after | Shuffled before | Shuffled after |
|---|---:|---:|---:|---:|
| circle-invite | 8.77 / 12.76 | 7.33 / 33.55 | 8.48 / 9.77 | 6.40 / 7.27 |
| circles-tab | 28.32 / 33.78 | 25.27 / 29.22 | 29.81 / 33.79 | 25.51 / 29.85 |
| circle-invites-tab | 32.00 / 37.44 | 29.25 / 31.77 | 31.22 / 39.75 | 28.02 / 32.99 |
| space-room | 15.24 / 17.76 | 12.65 / 16.82 | 15.70 / 17.68 | 13.75 / 42.78 |
| account-me | 11.49 / 635.10 | 11.71 / 45.33 | 11.82 / 447.03 | 10.75 / 12.90 |
| account-me-signed-in | 12.60 / 21.64 | 13.14 / 14.29 | 12.96 / 15.06 | 12.50 / 13.55 |

## Verification

- The targeted run passed 448 tests across 33 files, including role changes, read-only rooms, thumbnail rows, reused and changed QR links, friend identity, delayed contacts, rail menus, transfer startup and translation across startup.
- The strict UI checker reached all 1,504 render methods and 96,611 measured lines. This combines the current executable-line inventory and fresh tests with prior local and CI coverage mapped only to unchanged lines, as in the first comparison. It is not an independent rerun of every CI shard. No exemptions or thresholds changed.
- Application analysis, Dart binding analysis, localization regeneration and `git diff --check` passed. The native core pin is unchanged.
- After timing, I added assertions for the picker, search box, editable field and QR code after the stopwatch stops. All 15 benchmark rounds for that screen and the application analyzer passed again.
- All six timing processes passed 1,202 benchmark cases each, with 126 current and 124 prior screens. There were 124 in common. To reproduce the comparison, use the [original timing command](ui-performance-and-coverage.md#how-to-read-the-measurements) for blocks 1, 2 and 3. For the baseline, copy `test/support/benchmark_channels.dart` and call `answerBenchmarkChannels()` before loading the space harness in `test/release_ui_test.dart` and just after `_answerChannel()` in the repeated mounts in `test/themes_test.dart`. Keep each version's fixtures. Use `current-1.json` through `current-3.json` and `base-1.json` through `base-3.json` together in one directory, then run `dart tool/perf/compare.dart --blocks DIRECTORY`.
