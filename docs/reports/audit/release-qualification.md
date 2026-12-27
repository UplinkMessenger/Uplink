# Uplink 0.15.12+329 release checks

**20 December 2026 · Partial qualification.** The final comparison used main at `a28003e5d` plus the changes in this update. The host ran Flutter 3.47.6 and Dart 3.13.5 on macOS arm64. See [Testing Uplink](../../development/testing.md) for the commands and prerequisites.

Main subsequently added Mac startup changes at `a466ecfb0`. All 49 focused splash, startup, desktop store and source guard checks passed on the integrated code. The measurements below predate that upstream change.

## Test results

| Check | Result | Scope |
|---|---:|---|
| Offline Flutter | 6,920 of 6,921 passed | Includes the import check for all 880 eligible library files |
| Chrome | 16 of 16 passed | Two autoplay policies |
| Native and helper | 73 of 73 passed | All nine suites, including local inference and published helpers |
| UI render methods | 1,276 of 1,276 reached | Includes private state, painters and render objects |
| UI lines | 74,870 of 85,395 executed | 87.67%, strict gate failed |
| Full live qualification | Pending | Files deferred after the daily creation quota was exhausted |

The complete offline run used the 0.15.12 sources before the last Discord helper pin update and the Circle ordering fix. No tests were skipped in those offline batches. The one failure was an immediate Circle reply that could sort ahead of its question. After the fix all 93 focused checks passed, including a fixed clock, reverse-ordered IDs and a remote clock a minute ahead. A complete post-fix run is still outstanding.

The 10,525 uncovered UI lines include 432 in threads, 429 in hangouts, 336 in connected inboxes, 262 in Drop and 260 in Vault. All UI files had coverage data. Reaching each render method does not establish execution of every action or platform branch. The strict check continues to fail for missed lines or missing data.

## Changes and deployment

- The public share viewer recognizes `.apng`. Only `website/public/d/deal.js` was deployed. Both satellite.im and uplinkmessenger.com returned SHA-256 `042190b70c30e4761dc44d830187a25d7b0c1a1d03ac36fb35d61ca690aa441b`.
- Home keeps scroll containers and stable controls mounted when messages change. Home recorded 79 rebuilds against a limit below 80. The space view recorded 365 against a limit below 400.
- The app orders rapid replies and vote withdrawals consistently. Marketplace root API requests handle an empty path. Friend persistence handles account closure and reminder chips fit narrow screens.
- Added interaction checks for lock-screen calls, rejected sends, file operations, playback, roles, inboxes, private Vault edits, settings and relay setup. Profile image references use stock rendering with deterministic fixtures. Production sites and real accounts are unnecessary for these UI tests.
- The inference test used the pinned 27B Q4_K_M model on an isolated loopback Ollama server. The debug-only optional port leaves release builds on the default endpoint. The test requires the correct time and day from synthetic input.

## Performance

Each pair measured the same 124 layouts in the stock and modified app with 15 timed mounts per layout after warm-up. A regression requires a median increase over both 20% and 1 ms or a p90 increase over both 40% and 2 ms. Sign-in creates controllers on demand and theme previews reuse resolved styles by sheet, look and reading direction. The desktop emoji picker fixture now checks the actual popover dimensions.

**The seven screens remain inconsistent.** The three complete comparisons flagged 17, 59 and 81 layouts. The machine switched from AC to battery during the measurements and run durations varied from 87 to 149 seconds. These results cannot establish how much of the slowdown came from the patch. Every sample was retained. The table shows the median of the three per-run medians and the median of the three per-run p90s in milliseconds. The final column counts failed individual comparisons out of three.

| Layout | Stock median / p90 | Candidate median / p90 | Failures |
|---|---:|---:|---:|
| files-activity-wide | 21.18 / 25.56 | 19.57 / 35.77 | 1 |
| account-devices | 9.16 / 12.30 | 11.25 / 19.05 | 2 |
| account-signin-waiting | 15.96 / 24.37 | 17.44 / 26.72 | 2 |
| account-signin-code | 23.60 / 43.14 | 27.47 / 51.80 | 1 |
| account-signin-words | 24.27 / 38.30 | 32.60 / 45.49 | 3 |
| account-show-words | 9.68 / 12.75 | 9.21 / 16.75 | 2 |
| account-me | 22.57 / 32.81 | 32.99 / 41.64 | 2 |

## Live checks

The [manifest](../../../tool/ci/live_cases.json) specifies 142 VM cases and 10 Chrome calls in total across 20 official relays. Ten pairs cover friend requests, messaging, Files and TURN calls. Circle fan-out checks 380 directed deliveries. The suite excludes real-money transactions, moderator reports and physical input devices. The last mesh preflight found all 380 links up. This is a connectivity check only.

The full no-retry run still requires all 152 cases. A missing, repeated, skipped or failed case fails qualification. The temporary Files deferral does not change this inventory or the release check.

## Follow-up on 0.15.13 · 21 December 2026

Seven independent product defects have regression tests. For each check, we restored the old behavior in an isolated copy of the app and viewer while keeping the test inputs and clock controls. All seven checks failed for the reasons below. All seven passed with the [fixes](https://github.com/UplinkMessenger/Uplink/commit/8cec8db98) in place. This count excludes performance work, test fixtures, CI configuration and unresolved live failures.

| Affected behavior | Failure reproduced | Regression test |
|---|---|---|
| Public Files viewer | The image extension list omitted `.apng`. | [File kinds](../../../test/files/deal_link_test.dart) |
| Circle chat | Two messages sent in the same millisecond appeared in reverse order. | [Same-tick sends](../../../test/circles/claude_circle_test.dart) |
| Assistant DMs | An instant reply and the next prompt could share a timestamp and sort by random ID. | [Reply order after reload and out-of-order delivery](../../../test/claude/claude_dm_test.dart) |
| Polls | A withdrawal in the same clock tick as the vote was ignored. | [Vote and withdrawal across two devices](https://github.com/UplinkMessenger/core/blob/main/src/spaces/room/tests.rs) |
| Marketplace | The app tried to read the first segment of an empty path when decoding a response from `GET /market`. | [Root responses and refusals](../../../test/market/market_state_test.dart) |
| Friends | A pending save notified a disposed friends list after account closure. | [Account closure during a save](../../../test/friends/relay_journey_test.dart) |
| Reminders | The reminder text overflowed its row on a phone. | [Composer reminder](../../../test/plugins/plugin_surfaces_test.dart) |

Separate performance changes reduced redundant work on [Home](https://github.com/UplinkMessenger/Uplink/commit/425f2b5f7), [Thread and Presence](https://github.com/UplinkMessenger/Uplink/commit/45d5392d0). A local comparison of the pre-fix build and `ddf4e32fc` passed all 124 layouts with 45 measured mounts per side. Thread p90 fell from 30.87 to 26.80 ms. Presence p90 fell from 5.90 to 4.29 ms on phone and from 5.26 to 3.21 ms on desktop.

The [full run on 1baa62423](https://github.com/UplinkMessenger/Uplink/actions/runs/50706947691) passed all 21 Files cases, including the ten relay pairs and an APNG download. The Tor test failed. The final result for that run is 151 of 152, with no retries or deferred tests.
