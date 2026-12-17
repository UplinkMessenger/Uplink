# Uplink plugin decisions and release plan

17 December 2026 · [Original audit](plugins.md) · [Decision wizard](plugin-decisions.html) · [Implementation and verification](../plugin-workspaces.md)

**The returned sheet supersedes the audit’s recommendations.** All 54 questions were answered. F2 is explicitly open. The selected answers below are the product direction. The proposed destinations, acceptance checks and sequencing within the work are implementation guidance. This record does not start a pilot or change any app settings.

| Product decision | Scope |
| --- | --- |
| Core | 15 features, including the whole Replies and Translate experiences, recording, Scribe, both activity sources and Wallet |
| Other settings | Cleaner in Storage and Performance in Developer |
| Optional features | 10, including Live captions |
| Connections | 11 optional networks with on-demand downloads |
| Plugin platform | All six capabilities in the first development scope |
| New plugins | Channel Forms is the only pilot candidate. No pilot is scheduled. Nine ideas are saved for later. |

## Release order

| ID | Question | Selected answer | Meaning for the plan |
| --- | --- | --- | --- |
| R1 | First release | Fixes then pilot | Prioritize F1, F4 and F5. Include the extra views from F3. Any pilot follows the fixes. |
| R2 | First plugin | No pilot yet | No plugin is scheduled to launch. Channel Forms can be used as an internal example. |
| R3 | Next plugin | No second pick | Leave the second slot empty. |
| R4 | Settings migration | One release | Move all 15 features and both utilities in one user-facing change. Test the migration and rollback before release. |
| R5 | Pilot evaluation | Use this test | Keep the five-person, one-week evaluation from the wizard. The proposed adaptation below applies only if Channel Forms goes ahead. |

**How to read the pilot answers.** I02 identifies the candidate. R2 controls when to start. Thread Pairs was the original recommendation and is now in the later group. R4 concerns the settings migration. It does not set a launch date for the six capabilities or a pilot.

**Proposed Channel Forms evaluation.** Keep the original threshold of three of five participants returning within a week. For a form, count a return when someone uses the template again on a separate occasion and successfully places a previewed draft in the intended composer. Verify that all five can remove the form. Require zero wrong destinations. Also test cancellation over an existing draft, loss of channel access and changes of account before insertion. Sending stays a separate user action. This adaptation has not been selected separately.

## Fixes

| ID | Question | Selected answer | Acceptance check |
| --- | --- | --- | --- |
| F1 | Automated challenges | Fix first | No challenge attempts in Slack or Discord workspace channels, threads or forums with either group setting. Recheck the destination immediately before any send. Keep local review where automation is unavailable. |
| F2 | Consent on update and restore | Revisit | Leave the general update and restore policy open. Preserve the existing disclosure comparison as a reproducible case for that decision. |
| F3 | Overlapping inbox filters | Add views | Let a secondary view display a match already filed under Appointments. In the [fixture](plugin_checks_test.dart), all seven eligible examples should appear once in My Turn. Keep the primary category and count unread messages and alerts once. |
| F4 | Where a plugin works | Fix first | Show the actual device, circle, admin, connection and platform requirements. Verify that a circle-only feature never presents a device switch as sufficient. |
| F5 | Catalog and release checks | Fix first | Keep reserved names, destinations, defaults, availability and documentation aligned. Check the new Codex reservation and verify Search in both Discord layouts. |

## One settings migration

The recommended implementation keeps the current feature IDs, choices, sync keys, circle settings, old links and rollback path. Make a core feature discoverable without a Marketplace install. Preserve whether it is enabled. Keep language downloads, recording, transcription, presence sharing, wallet setup and individual transaction confirmations under user control. Preserve platform and store exclusions, including [Wallet in the App Store build](../../lib/store_build.dart#L57).

| ID | Feature | Selected answer | Proposed home |
| --- | --- | --- | --- |
| C1 | Codes | Move to core | Messages → Codes |
| C2 | Kinds of text | Move to core | Messages → Filters |
| C3 | Spam filter | Move to core | Safety → Spam |
| C4 | Unknown numbers | Move to core | Safety → New senders |
| C5 | Quiet hours | Move to core | Notifications → Quiet hours |
| C6 | Link previews | Move to core | Messages → Previews |
| C7 | Quick actions | Move to core | Messages → Detected details |
| C8 | Auto leveler | Move to core | Calls → Playback |
| S1 | Replies | Move to core | Messages → Replies, including suggestions and follow-up |
| S2 | Translate | Move to core | Messages → Translation, including manual and continuous modes |
| O2 | Record call | Move to core | Calls → Recording |
| O3 | Scribe | Move to core | Calls → Transcription |
| O8 | Game activity | Move to core | Presence → Game activity |
| O9 | Music activity | Move to core | Presence → Music activity |
| O13 | Wallet | Move to core | Wallet settings and supported chat actions |
| S4 | Cleaner | Move to Storage | Storage → Clean up texts |
| S5 | Performance | Move to Developer | Developer → Diagnostics |

Verify a clean install, a customized upgrade and rollback. Test a device with recording disabled, a circle with separate recording settings, a computer without a paired phone and a build without Wallet. No feature should start publishing activity, transcribing a call or initiating a download just because its settings moved.

### Optional catalog

| ID | Feature | Selected answer |
| --- | --- | --- |
| S3 | Live captions | Keep optional |
| O1 | Human check | Keep optional |
| O4 | Watch together | Keep optional |
| O5 | Soundboard | Keep optional |
| O6 | Spotify | Keep optional |
| O7 | Voice changer | Keep optional |
| O10 | Notion | Keep optional |
| O11 | Claude | Keep optional |
| O12 | Codex | Keep optional |
| O14 | Discord cloner | Keep optional |

### Network delivery

| ID | Question | Selected answer |
| --- | --- | --- |
| N1 | Network adapters | Use connection controls |

> use connection controls but keep each network out of the core stack downloaded only when enabled

Use **Connect**, **Manage** and **Disconnect** from both discovery routes. Core can list a network and manage its lifecycle. Each provider's implementation and runtime belong in its own optional download. Maintain one state across the two entry points. Show availability, download progress, failure and retry before presenting a connection as usable.

**Gaps at the time of the audit**

- The [desktop helper store](../../lib/inbox/helper_store.dart#L1) handles on-demand binaries, but it can also use bundled files. [The pinned artifacts](../../lib/inbox/helper_pins.g.dart#L8) cover different sets of platforms. Telegram, Signal, WhatsApp, Matrix, Messenger, Instagram, Discord, X and Slack use a library or helper. The [app still constructs the adapters](../../lib/inbox/inbox.dart#L1164). Externalizing the binary alone leaves provider code in the base app.
- [Teams](../../lib/inbox/teams.dart) and [Google Chat](../../lib/inbox/google_chat.dart) have app-resident clients. They need a separate delivery path to satisfy N1.
- The [current Android build](../../android/app/build.gradle.kts#L44) packages native components. The desktop fetcher excludes phones. A separately installable Android route needs a platform-specific proof before claiming coverage. Preserve existing unavailable states on web and restricted builds.

**Proposed verification.** Inspect release contents and start from a clean profile. Browsing the catalog should download no adapters. Enabling Slack should fetch only Slack. Verify cancellation, retry, offline restart with a verified cached copy, explicit disconnect and an unavailable build. Test [synced switches](../../lib/plugins/plugin_sync.dart#L200) separately. The sheet does not say whether enabling on one device should trigger a download elsewhere. Prefer asking locally before that first download.

## First development scope

All six choices carry the same priority. The dependency order below is for engineering and testing.

| ID | Capability | Selected answer | First proof |
| --- | --- | --- | --- |
| P1 | Reliable conversation links | Build first | Resolve a Slack reply and a Discord forum post across restarts. Distinguish two accounts with identically named channels. |
| P2 | Scoped permissions | Build first | Grant one destination. Deny stale, revoked and wrong-account actions, including after switching teams. |
| P3 | Open, show a form or draft | Build first | Use P1 and P2 to open the right source and preview a draft. Keep existing text intact on cancel. |
| P4 | Private collections | Build first | Store account-scoped references locally. Verify removal, expiry and sign-out cleanup. |
| P5 | Reviewed form packs | Build first | Build a declarative form, preview it with fake data and check the reviewer output. Test a desktop without SMS. |
| P6 | Selected changes | Build first | Use first-party fixtures for a selected item's edits and deletion. Replay out-of-order events, reconnects, stale state and lost access. |

**Unresolved interaction between F2 and P5.** Work on the form parser, preview, author tools and review tests can proceed independently. Before distributing packs with new abilities, decide what happens when a later release broadens permissions or sync restores a newer pack. One option is to require local confirmation for broader effects and retain the last permitted version where possible. F2 remains open. No change to existing update behavior is implied.

## Plugin candidates

| ID | Idea | Selected answer |
| --- | --- | --- |
| I01 | Thread Pairs | Later |
| I02 | Channel Forms | Pilot |
| I03 | Build Watch | Later |
| I04 | Open Seat | Later |
| I05 | Call and Return | Later |
| I06 | Plan Changes | Later |
| I07 | Spoiler Curtain | Later |
| I08 | Table Mix | Later |
| I09 | Playtest Markers | Later |
| I10 | My Turn | Later |

The [My Turn sample](myturn.uplinkplugin) remains useful as a regression fixture for F3. The sample does not put it in the pilot queue.
