# Uplink plugin audit and product decisions

17 December 2026 · Uplink 0.14.1+303 · [Decision wizard](plugin-decisions.html) · [Offline checks](plugin_checks_test.dart) · [Example pack](myturn.uplinkplugin)

**[Returned decisions and release plan](plugin-release-plan.md)** take precedence over the original recommendations below. The selected direction moves 15 features into core in one settings release. Channel Forms is the sole pilot candidate, with no start scheduled.

Open the [wizard](plugin-decisions.html) in a browser. **Use suggestions** fills only the unanswered items in the current step. Select an answer again to clear it, or add your own direction under **Note**. The final sheet flags dependencies and preserves unanswered decisions. Copy it into the conversation or attach the Markdown or JSON export. The wizard runs locally and saves in this browser when storage is available.

**Start with Thread Pairs.** A community manager can connect a Discord bug report to the Slack thread where engineers are working on it. Each conversation stays with its audience. A private shortcut in either direction is useful even before Uplink can notice new replies. This is something Uplink is unusually well placed to do because the same person already has both conversations open here.

**Move eight familiar features into normal settings.** Keep their switches and the registry behind them. Separate personal tools, connections, circle permissions and reviewed extensions in the interface. Give outside developers a way to add a form or act on one selected message without giving them a whole inbox.

**Fix two behaviors before expanding access.** In offline tests, Human check attempted to post to new workspace channels when group checking was enabled. A pack update could change whether a tab removes texts from Messages without changing the permission review. [Reproduction and proposed fixes](#what-to-fix-first)

This is a product and implementation audit of the working tree, including the in-progress Codex integration. Counts describe source and simulated behavior, not Marketplace adoption. I did not inspect customer messages, use live accounts, install a plugin, change product behavior or publish anything.

## What ships

| Count | What it measures |
| ---: | --- |
| 38 | Entries in [shippedPlugins](../../lib/plugins/registry.dart#L52), including 27 features and [11 network adapters](../../lib/plugins/networks.dart). The clean commit at the start had 37. |
| 9 | Feature switches on by default. All network switches default off. A restored connection may already be active. |
| 10 | Features with circle scope. Eight also support the device. Only Notion and Spotify declare circle alone. None declares server scope. |
| 18 | Named UI slots. Shipped plugins populate 10. All five workspace slots have UI callers and **zero shipped providers**. |
| 13 | Entries retained by the [App Store filter](../../lib/store_build.dart). Separate iOS restrictions disable reviewed packs. The [browser app](../../lib/web/app.dart#L206) installs an empty registry and disables packs. |
| 2 | Example files in the [plugins repository](../../plugins/examples/README.md), Bills and Parcels. This is a sample count. Live listings were outside this review. |

### One catalog currently represents four different things

| What the person adds | Who can build it today | What actually changes |
| --- | --- | --- |
| [Built-in feature](../../lib/plugins/plugin.dart#L1070) | App contributors, in Dart | Usually a preference. Some supply actions, widgets, classifiers or text rules. Others control app services directly. |
| [Connection](../../lib/plugins/networks.dart#L24) | App and bridge contributors | The network's own switch starts a connection. A desktop helper may download. Removing a signed-in connection can sign the person out. |
| [Circle feature](../../lib/ui/circles/circle_settings.dart#L611) | App contributors, enabled by a permitted circle admin | A signed circle setting controls availability in that circle. Devices still do the work. A circle switch and a member's consent are separate decisions. |
| [Reviewed or development pack](../../lib/plugins/pack/pack_plugin.dart) | Outside developers, as JSON rules | A file is parsed into existing hooks. Reviews, updates and withdrawals apply to Marketplace copies. Development copies have a different lifecycle. |

The [space SDK](../../lib/voice/message_card.dart) is another route for developers. A bot or game can participate in an Uplink space and send formatted messages. That does not grant access to the user's Slack connection, Discord account or Flutter UI. The [app API](../../lib/api/methods.dart#L303) can manage switches and try rules during development. It is not a sandbox for downloaded code.

## What belongs in core

The test for core is whether people should find the capability at the moment they need it, and whether other parts of Uplink rely on it. Core placement can keep features off by default. A provider, a special social workflow, an external service or a powerful automation should remain an explicit choice.

### Move eight features into normal settings

| Current feature | Default | Destination and boundary |
| --- | --- | --- |
| [Codes](../../lib/plugins/codes.dart) | On | **Messages → Codes.** Keep copy, company identification and the tab together. Code protection remains active even when the tab is off. [Network service messages](../../lib/ui/inbox_ui.dart#L168) and [Android notifications](../../android/app/src/main/kotlin/com/infamousvague/ghostmessaging/Notifier.kt#L263) already understand codes. |
| [Kinds of text](../../lib/plugins/kinds.dart) | On | **Messages → Filters.** Offer categories and custom words here. Let optional packs provide extra views alongside categories. |
| [Spam filter](../../lib/plugins/spam.dart) | On | **Safety → Spam.** Combine explanations and recovery with [network scam handling](../../lib/inbox/scams.dart). Keep the source-specific rules separate. |
| [Unknown numbers](../../lib/plugins/strangers.dart) | On | **Safety → New senders.** Keep Save, Block and dismissal beside the first conversation. Label guesses as guesses. |
| [Quiet hours](../../lib/plugins/quiet.dart) | On | **Notifications.** Separate the schedule, which starts off, from category silencing. Preserve [Android's background rules](../../lib/plugins/notify_hush.dart), network mutes and explicit user exceptions. |
| [Link previews](../../lib/plugins/embeds.dart) | On | **Messages → Previews.** Share one policy across texts, spaces and [workspace cards](../../lib/ui/inbox_cards.dart#L145). Keep the off switch, known-site option, relay fetching and private file exclusions. |
| [Quick actions](../../lib/plugins/actions.dart) | On | **Messages → Detected details.** Calendar, map, phone and parcel actions should use the same renderer wherever supported. Require a tap before leaving the app. |
| [Auto leveler](../../lib/plugins/auto_leveler.dart) | Off | **Calls → Playback.** This changes only what the listener hears. Let the listener override a circle default. Preserve existing effective settings on upgrade until they choose. |

### Split three features and move two utilities

| Current feature | Default | Recommendation |
| --- | --- | --- |
| [Replies](../../lib/plugins/replies.dart) | On | Put manual follow-up beside [Snooze](../../lib/snooze.dart). Separate suggestions and inferred promises. Preserve today's choices. Keep local models optional. |
| [Translate](../../lib/plugins/translate.dart) | Off | Expose **Translate this message** on supported devices. Keep continuous translation, model downloads and language choices opt-in. The [current host](../../lib/plugins/translate_host.dart) depends on phone translation, including from a paired computer. |
| [Live captions](../../lib/plugins/live_captions.dart) | Off | Put the display control in call accessibility. Keep sharing a speaker's transcribed words explicit. [Captions](../../lib/voice/captions.dart) can involve other speakers' devices. Never infer permission to record or retain them. |
| [Cleaner](../../lib/plugins/cleaner.dart) | On | Put bulk deletion in **Storage → Clean up texts**. Keep the empty initial selection, preview, final confirmation and Stop. No automatic deletion. |
| [Performance](../../lib/plugins/performance.dart) | Off | Put the overlay in **Developer → Diagnostics**. It samples in the background, so keep it off until requested. |

### Keep fourteen as optional features

| Features | Product boundary |
| --- | --- |
| [Human check](../../lib/plugins/human_check.dart) | Keep a private request inbox in Safety. Separate the automated challenge, limited to eligible destinations and services. |
| [Record call](../../lib/plugins/record_call.dart) and [Scribe](../../lib/plugins/scribe.dart) | Offer together as an optional recording workflow. Show where files go, whose voice was included and whether a transcript will persist. Let people choose transcription independently. |
| [Watch together](../../lib/plugins/watch_together.dart), [Soundboard](../../lib/plugins/soundboard.dart) and [Spotify](../../lib/plugins/spotify.dart) | Surface when useful in a call or Files space. Keep rights to start, local volume and provider setup distinct. |
| [Voice changer](../../lib/plugins/voice_changer.dart) | Separate local effects from the external voice-message service. Do not bundle the two permissions. |
| [Game activity](../../lib/plugins/game_activity.dart) and [Music activity](../../lib/plugins/music_activity.dart) | Put audience controls in core Presence. Keep each detection source optional and make the shared result visible before enabling. |
| [Notion](../../lib/plugins/notion.dart), [Claude and Codex](../../lib/circles/claude.dart#L68) | Share a setup and disclosure UI. Distinguish private tasks, circle questions and sharing selected content. Notion describes a shared circle token, while the assistants describe keys held by a device. Prefer device-held credentials for future providers. |
| [Wallet](../../lib/plugins/wallet.dart) | Keep explicit setup and transaction confirmation outside generic plugin actions. |
| [Discord cloner](../../lib/plugins/discord_cloner.dart) | Put the optional entry under **Import a community**. Default to structure only. Preview the destination audience before copying any history. Live Discord browsing already has a separate home. |

**Keep all eleven adapters optional.** Telegram, Signal, WhatsApp, Matrix, Microsoft Teams, Google Chat, Messenger, Instagram, Discord, X and Slack [already share a switch](../../lib/plugins/networks.dart#L5) between Connections and Marketplace for each service. Keep both discovery routes. Replace the generic **Add** and **Remove** actions on these listings with **Connect**, **Manage** and **Disconnect**. Core owns navigation, routing, threads, notification policy, connection health and sign-out. Preserve helper downloads on demand, the warnings for unofficial connections and an explicit sign-out step. Keep **Hide server** and **Stop syncing** distinct.

**Migration.** Start by changing discovery and labels. Retain registry order, IDs, `plugin_<id>` preferences, `inbox_on_<network>`, section IDs, manual filing, API names, sync history and existing circle manifests. Retain retired names in the kit. Old Marketplace and Settings links should open the new controls. Avoid a second preference store or a silent change to a default. Test upgrade, rollback, paired and standalone devices before removing duplicate cards.

## What to fix first

### 1. Keep automated challenges out of workspace channels

[Human check](../../lib/plugins/human_check.dart#L102) is off by default. Its description rules out groups, yet settings offer **Groups too**. The [review loop](../../lib/inbox/human_check.dart#L396) considers new chats. A channel can be a group in that model. The [send path](../../lib/inbox/human_check.dart#L523) needs a stricter destination check.

I established an empty baseline with a fake signed-in helper, then added a joined channel with one unread message. With the network selected and groups off, there were zero send requests. With groups on there was **one send request per service**, Slack and Discord, and both challenges entered the asked state. Nothing left the test process. This demonstrates an attempt, not delivery by a provider.

**Before enabling more actions**, let core decide which operations are permitted for a network, account and destination. Check at selection and again at execution. Unknown types, bots, channels, private channels, forums and threads should be ineligible for challenges. Keep a silent local review queue where sending isn't supported. Disable automated sends through ordinary Discord accounts. [Discord's self-bot policy](https://support.discord.com/hc/en-us/articles/115002192352-Automated-User-Accounts-Self-Bots) rules these out even if a user has turned on the plugin. Test DMs, groups, workspace membership changes, duplicate events and both toggle positions.

### 2. Review the effects of updates and restores

[packGrew](../../lib/ui/market/market_flows.dart#L185) compares rendered permission and feature descriptions. [The disclosure](../../lib/plugins/pack/format.dart#L63) says tabs remove texts from Messages even for a second view. [The list](../../lib/plugins/list.dart#L307) actually respects `leavesMain`. I changed My Turn 0.1 to 0.2 with just that flag flipped from false to true. The comparison found **zero new features and zero new permissions**. It would qualify for the user-initiated [bulk update](../../lib/ui/market/market_flows.dart#L392) path.

A separate issue arises on another device. [Plugin sync](../../lib/plugins/plugin_sync.dart#L452) carries enabled state for signed-in users by default. It skips development packs, settings and sign-ins. An off change keeps the local pack and won't disconnect a signed-in service. A [missing pack](../../lib/plugins/plugin_sync.dart#L551) may be restored from a newer reviewed listing, without comparing that release with the effects originally accepted. [Tests](../../test/plugin_sync_test.dart) cover installing a newer release. Review by Uplink and consent on a device serve different purposes.

**Store a machine-readable grant.** Compare data source, target, trigger, access, retention, link destination and effects, including removing from Messages. Bind review to the verified version and digest. Generate accurate disclosure from those fields. For a broader grant, keep the old safe version if still allowed or pause and ask locally. Sync intent only. Test wider, narrower, renamed and withdrawn updates, missing approvals, and restoring a phone-only capability onto a desktop.

### 3. Let extra views coexist with the primary category

[My Turn](myturn.uplinkplugin) is a working English-language v1 pack. It recognizes a waitlist opening with a stated hold time. It requests only sorting, keeps the text in Messages and shows the original window. It cannot tell how many minutes remain. **“Your table is now ready. Please return within 10 minutes.”** showed **10 min**. Removing “now” gave the text to [Appointments](../../lib/plugins/kinds.dart#L321) instead.

| Synthetic trial | Result |
| --- | --- |
| Seven intended matches, pack alone | 7 showed the right window |
| Same seven with default built-ins | 5 reached My Turn. Turning off Appointments recovered both missing cases. |
| Seven near misses, including a code, and 16 kit samples | 0 selected |
| Same matching content attributed to Slack or Discord | 0 selected |

[The registry](../../lib/plugins/registry.dart) picks a primary section in order. [Try it](../../lib/plugins/pack/trial.dart) already detects when another feature wins. Surface that explanation at install. Add an explicit secondary-view type that can reference an eligible conversation without taking ownership. Keep manual filing, safety filters, hidden chats, unread state and notification priority authoritative. Test two matching views with one notification and one unread count. Don't reorder the registry just to improve this demo.

### 4. Show where a plugin really works

The [shelf](../../lib/ui/plugins_page/plugins_page.dart#L557) describes personal availability and the [detail switch](../../lib/ui/plugins_page/plugin_detail.dart#L254) uses device state. Spotify and Notion declare circle-only scope. For dual features, [circle resolution](../../lib/plugins/registry.dart#L410) can override a device setting. A successful **Add** can leave the desired control absent.

Show **For me**, **Choose a circle**, **Needs an admin**, **Requires recording** or **Connect an account** as appropriate. Derive these from target, platform and dependencies, including Scribe's recording workflow. Replace [per-ID settings branches](../../lib/ui/circles/circle_settings.dart#L642) incrementally. Report success after the feature actually becomes usable. A switch event by itself is a poor activation metric.

### 5. Make the catalog checkable at release

Generate the feature matrix, reserved IDs and names, defaults, scopes, app variants, dependencies and help links from one inventory. Keep human-written examples. The [plugin guide](../../docs-src/pages/plugins.html) describes Claude as circle-only and omits Codex and Discord cloner from the feature table. [Marketplace copy](../../lib/ui/market/market_flows.dart#L111) about device-only installs needs to explain sync. The [README](../../README.md) description of other networks as messaging-only misses [Discord voice](../../lib/inbox/discord_voice.dart). Fix the two test failures below and check each layout's actual commands on release.

## Slack and Discord

[All five slots](../../lib/plugins/plugin.dart#L680) below have call sites. None has a provider in the inventory. Their presence makes a small first-party experiment possible now.

| Surface | First use | Missing piece |
| --- | --- | --- |
| [Workspace menu](../../lib/ui/workspace/workspace_screen.dart#L765) | Manage private pairs and forms | Per-account and per-workspace grants |
| [Sidebar](../../lib/ui/workspace/workspace_screen.dart#L266) | Saved pairs with accessible destinations | Private local state and navigation |
| [Channel header](../../lib/ui/workspace/workspace_pages.dart#L1034) | Open a saved template | Channel capabilities and current thread |
| [Above composer](../../lib/ui/workspace/workspace_pages.dart#L1120) | Preview a form result | Safe insertion without replacing an existing draft |
| [Message menu](../../lib/ui/workspace/workspace_pages.dart#L1202) | Pair this thread or watch a build | Stable reference to the selected item and its parent |

[WorkspacePluginHost](../../lib/ui/workspace/workspace_pages.dart#L1209) provides preferences, a toast, copy and presentation. Open, write, file, mark read, delete and reload are empty methods. Workspace actions run directly. [The place objects](../../lib/plugins/plugin.dart#L608) include useful identifiers and sometimes text, but lack a complete destination and permission model. Device enablement is too broad. The other unused shipped slots are conversation header, composer button and circle menu. I found no circle menu call site. Audit actual consumers before promising a slot to authors.

| Difference | Slack | Discord |
| --- | --- | --- |
| Account boundary | Each connected team matters, including for DMs. | A single account spans servers. DMs can sit outside every server. |
| Thread identity | Retain channel and root timestamp even when picking a reply. | Keep parent channel and the child thread or forum post. A message ID alone loses the route. |
| Availability | Check membership, archive status and the active team. | Check membership, permissions, slow mode, muted state, hidden servers and servers excluded from sync separately. Voice capacity is its own capability. |

Use [workspace features](../../lib/inbox/workspaces.dart), the [account adapter](../../lib/inbox/account_helper.dart#L181), [Slack protocol](../../sidecar/slack/PROTOCOL.md) and [Discord protocol](../../sidecar/discord/PROTOCOL.md). Partial local history must never imply “no one replied.” Keep a cached item marked stale until refreshed. Native [Slack shortcuts](https://docs.slack.dev/interactivity/implementing-shortcuts/) and [Discord message commands](https://docs.discord.com/developers/interactions/application-commands) are useful interaction precedents. The proposals here run inside Uplink. Remote app actions would need separate supported integrations.

## How to make plugins more powerful

### Keep the v1 contract

The [kit](../../packages/uplink_plugin_kit/lib/format.dart) accepts JSON in `.uplinkplugin` files, with legacy `.ghostplugin` support. Limits include 256 KiB and 200 phrases per pack, 16 packs and 1,600 phrases per device. Packs can define tags, tabs, filters, rows, settings and buttons. The four action locations are the list conversation menu, conversation header, message menu and row where supported. Buttons can show text, copy, write a draft, mark read, move or open a fixed link. [Incoming mute and mark-read](../../lib/plugins/list.dart#L469) require a separate phone opt-in.

[packSees](../../lib/plugins/pack/format.dart#L29) restricts the input to identifiable incoming one-to-one SMS from noncontacts, excluding Uplink-encrypted conversations. [packMayAct](../../lib/plugins/pack/format.dart#L44) adds protection for codes and pending codes when sorting, drawing rows and acting on incoming messages. A new workspace format should leave these rules alone. Keep [review checks on load](../../lib/plugins/pack/installed.dart), [relay validation](../../relay/lib/market_pack.dart), withdrawal, rollback protection, runtime budgets, [action checks](../../lib/plugins/pack/gated_host.dart) and development isolation.

### Six changes, in dependency order

| Decision | Smallest useful change | Boundary and proof |
| --- | --- | --- |
| P1 · Address conversations | Issue opaque references scoped to provider, account, team or server, chat, parent, root and selected message. Resolve with the host's [thread navigation](../../lib/ui/inbox_ui.dart#L411). | Never persist a [list hash](../../lib/plugins/list.dart#L192) as the route. Pair two identical channel names under different accounts, reopen after restart, then revoke one. No fallback to the wrong channel. |
| P2 · Scope actions | Add a single host dispatcher for device, circle, workspace and channel grants. Show the target and requested effects. Give an action an explicit result such as unavailable, denied, stale or completed. | Start with one deliberate selection. No ambient private-channel or DM access. Recheck on use, removal, membership change and sign-out. Apply to first-party integrations too. |
| P3 · Give the host useful verbs | Add **Open source**, **Show form** and **Insert draft** one at a time. Resolve the destination again and preserve unsent text. Use [current channel state](../../lib/ui/workspace/workspace_pages.dart#L1171) plus a known target, write permission, archive and slow-mode check. | Inserting never sends. Preview includes provider, account, channel and thread. Test switching channels while the form is open. Never silently retarget. |
| P4 · Remember a few choices | Host-owned private collections for pairs and watches, separated by plugin, account and device. Store references and user labels, expire stale records and let users inspect and clear them. | Start with at most 50 pairs per account, no message bodies, no cloud sync. Purge inaccessible sides and derived content on revoke or logout. This is a proposed limit. |
| P5 · Pilot reviewed forms | Add a versioned declarative format, provisionally `ghost-plugin/2`. Begin with typed fields, required checks, a template, preview and a composer action. Offer synthetic fixtures, a capability diff, a preview of unavailable actions and a reason when another plugin wins. | Fix the [desktop SMS prerequisite](../../lib/ui/market/market_flows.dart#L42) per capability. Ship parser, relay, author kit, review UI, translations and runtime together. Older clients decline unknown formats. Preserve store and web restrictions. |
| P6 · Observe selected changes later | Start with first-party watches for explicitly selected objects. Process permitted cached edits, deletions, reactions, thread updates or voice counts. Deduplicate by reference and revision. Collapse reconnects. | No raw firehose. Respect mute, hidden and stopped-sync states. Test deletion before replay, lost access, offline gaps, battery cost and expiry. Expose narrowly typed events to packs only after the pilot proves their value. |

**Keep execution separate from presentation.** [SDK cards](../../lib/voice/message_card.dart#L5), [native plugin notes](../../lib/voice/plugin_note.dart) and [provider cards](../../lib/ui/inbox_cards.dart) can share visual elements and accessible plain-text fallbacks. Preserve origin and private-file rules. A remote message cannot grant itself a local action. Keep executable downloads, credentials, unrestricted networking, audio streams, full history and background sending out of packs. For remote coordination use an authorized app or an Uplink space bot with separate permissions.

### What an author could ship first

For **Channel Forms**, an author declares a title, where the form can appear, a short build field, a platform picker, required reproduction steps and a plain-text template. The person adding it chooses the destination channel. Core owns the fields, validates lengths, escapes provider formatting and previews the exact draft. An author receives no text from the current conversation. If the channel is archived before insertion, preserve the form locally for the current session and explain why the draft could not be placed. No automatic fallback to a different channel.

An author should be able to replay that flow with fake channels in the same tool they use to [try text packs](../../lib/plugins/pack/trial.dart). Include read-only Slack channels, Discord forum threads, an existing draft, lost permissions and two accounts with similarly named channels. Show exactly which permission or feature blocks each case. This gives reviewers repeatable examples and makes the first author kit useful even without a live provider account.

## Ten plugin proposals

These are new workflows relative to the inspected catalog. Effort is relative to today's code. Small uses current rules, medium needs a bounded host or UI change, large crosses services or needs a new data path. Each has a test that could change the decision.

### Slack and Discord

1. **Thread Pairs** · First pilot · Medium · First-party, P1–P4. A community manager selects “Pair this thread” on a Discord forum report, then picks the Slack discussion. A private sidebar opens the counterpart in one tap. No copied text, shared backlink, new messages or unread changes just from pairing. Unlike [merged DMs](../../lib/inbox/merged_chats.dart), two audiences stay separate. Test whether people return through the shortcut a second time. A wrong destination blocks release.
2. **Channel Forms** · Next · Medium · First reviewed v2 pack, P1–P3 and P5. A tester opens a channel-specific bug template, enters build, device and reproduction steps, then previews a Slack reply or Discord post in the existing composer. The template never sees channel history. Test whether people complete more fields with fewer clarification replies and can safely cancel over an existing draft.
3. **Build Watch** · Later · Large · First-party, P1–P4 and P6. Pick a deploy message in Slack or a Discord build card. A private row shows the last observed state even when the bot keeps editing the same post. Distinguish stale, unknown and failed. Try one known provider first, replay edits out of order and measure false transitions. This catches changes a new-message digest misses.
4. **Open Seat** · Later · Medium · Discord voice, P2, P4, P6. On a full [voice channel](../../lib/inbox/discord_voice.dart#L80), ask once for the next opening. Show one short-lived prompt while the count is below the limit, with a fresh check on tap. Keep names out of the watch. Never auto-join. Test a room repeatedly filling, reconnecting and losing permissions.
5. **Call and Return** · Later · Large · First-party, P1–P4. From a Slack reply or Discord forum post, prepare an Uplink call invite. After the call, offer a single user-written outcome as a draft back at the exact source. Two separate send decisions. No transcript, participant list or recording required. Test whether teams actually close the loop after calls without posting to the parent channel by mistake.

### Messages, calls, communities and games

6. **Plan Changes** · Next · Medium · First-party. Pin a proposed time and place from a text or DM. Select a later correction to see “7 → 8” and “Patio → Lobby” before updating a reminder. Start with two hand-picked messages and a user-confirmed time zone. [Snooze](../../lib/snooze.dart) can supply the reminder. Test ambiguous dates and two unrelated plans from the same sender.
7. **Spoiler Curtain** · Later · Large · First-party. Set “watched through episode 4” for a show in a circle or Discord channel. Fold explicitly tagged later episodes on this device, including previews, search excerpts and [TLDR](../../lib/tldr.dart#L134). Reveal one without advancing progress. Start with exact tags and disclose uncovered surfaces. Test notifications and quoted replies before claiming coverage.
8. **Table Mix** · Later · Large · Native call experiment. Arrange familiar voices left, center and right on headphones to separate overlapping speakers. Keep seats stable through reconnects. This complements volume leveling and the [recording mixer](../../lib/voice/recording_playback.dart). First prove independent live stereo output on one desktop backend. Provide mono reset and measure identification accuracy against ordinary playback.
9. **Playtest Markers** · Later · Large · Game SDK and space extension. During a playtest the game offers a build identifier and checkpoint. The tester taps “Mark bug” and adds a repro note. Attach a [recording marker](../../lib/voice/recorder.dart#L150) only if recording is already active. Start with a text card and explicit sharing. Evaluate how often developers can reproduce the issue. A separate approved handoff to Claude or Codex can come later. The [SDK](../../../uplink-sdk/README.md), [Unity](../../../uplink-unity/README.md) and [Unreal](../../../uplink-unreal/README.md) provide starting points for chat. The game must supply checkpoint data.
10. **My Turn** · Try now · Small · [Included v1 pack](myturn.uplinkplugin). Find short-lived table and waitlist openings among ordinary SMS. The row displays the promised window. Keep the original time visible and leave verification codes alone. Use the seven-case comparison above as the acceptance test for secondary views. Expand independently labeled examples before listing it.

## Recommended sequence

1. **Correctness first.** Fix channel eligibility, consent comparison and restore behavior. Make both failing tests green. Require zero unintended effects in a replay of the offline checks.
2. **Discovery and a manual pilot.** Move the controls without changing underlying switches. Build Thread Pairs for one Slack team and one Discord server on desktop. Skip background watches and message access. In a small opt-in trial, ask five people who already handle community issues to pair real threads themselves. Continue if at least three reuse a pair in a week, removal works, and no wrong-target navigation occurs. This is a proposed decision threshold.
3. **Prove developer value.** Give two independent authors Channel Forms fixtures and My Turn's conflict case. Check whether they can preview, diagnose and publish a reviewed pack without an app patch. Expand only if the exercises succeed, grant changes are legible and a computer without SMS can run the form. Try Plan Changes for personal use in parallel if capacity permits.
4. **Decide on events.** Prototype Build Watch or Open Seat against recorded synthetic updates before opening a wider surface. Collect only consented aggregate counts of completed actions, errors, repeats and reversals. Keep bodies, names, IDs and destinations out of analytics. No usage telemetry informed these rankings.

## Verification

This is a targeted source audit and offline test selection. It excludes live catalog volume, adoption, actual provider delivery, production review keys and cross-device hardware tests. Working-tree changes during the audit included Codex. Results describe the inspected snapshot.

- **880 passed, two failed** in the combined Flutter selection. [Reserved names](../../test/plugin_kit_lists_test.dart) lacks `codex` in the [kit](../../packages/uplink_plugin_kit/lib/names.dart). [Discord server UI](../../test/discord_servers_test.dart#L445) expected a `workspace-search` row. The [tree layout](../../lib/ui/workspace/workspace_screen.dart#L312) omits it and [the menu](../../lib/ui/workspace/workspace_screen.dart#L759) retains search. Verify both layouts before changing the assertion.
- **89 passed** in the relay Marketplace suite.
- **21 passed** in the standalone [Plugin Kit](../../packages/uplink_plugin_kit/test), covering canonical encoding and review verification.
- **Eight passed** in the [offline companion](plugin_checks_test.dart). The companion prints observations for grants, inventory and fake sends. Passing these diagnostics confirms the test setup and controls. The findings still require fixes. Analysis of that file was clean.
- **Wizard** tested in Chromium and WebKit with synthetic choices. Checks covered all 54 answers, partial export, notes, resume, dependency warnings, reset, both download formats and the copy payload using a simulated clipboard. Layout checks included 320, 390 and 1,366 pixel widths.

Reproduce from the Uplink checkout using zsh with project dependencies already installed.

```sh
flutter test --no-pub --reporter expanded docs/audit/plugin_checks_test.dart
(cd relay && dart test test/market*_test.dart)
(cd packages/uplink_plugin_kit && dart test)
flutter test --no-pub --reporter expanded --concurrency=4 \
  test/plugin*_test.dart \
  test/pack_*_test.dart \
  test/market*_test.dart \
  test/slack_workspaces_test.dart \
  test/discord_servers_test.dart \
  test/discord_voice_test.dart \
  test/inbox_{plugins,threads,alerts,reactions}_test.dart \
  test/workspace*_test.dart \
  test/merged_chats_test.dart \
  test/human_check_test.dart \
  test/plugins/translate_test.dart \
  test/{store_build,notify_hush,auto_leveler,call_recording,game_activity,music_activity,notion_plugin,soundboard,spotify_queue,voice_changer,tldr_dashboard,inbox_scams,codex,api_plugins_dev,dev_plugins_settings,human_check_startup}_test.dart \
  test/discord_clone/{mapping,archive,cloner}_test.dart
```
