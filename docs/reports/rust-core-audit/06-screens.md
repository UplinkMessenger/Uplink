# What the screens work out

This part is everything a person sees: `lib/ui`, the Glacier kit and the icons, and the rules for a chat in `lib/chat`. It is 193,416 lines of Dart (`wc`: `lib/ui` 175,178, `packages/glacier/lib` 11,968, `lib/chat` 4,520, `packages/uplink_icons/lib` 1,750). Most of it draws, and stays. About 25,600 lines, one in eight, decide something instead: which conversation comes first, who may do what in a circle, what a reaction text belongs to. Treat that as the upper end, since the second readers found several first counts too high. The most useful thing to know is that **speed is a reason for only a few of these pieces**. The slowest things on this list have a cure in Dart today. The real gain is that another face could be drawn on the same answers, and that rules now written two to fifteen times would be written once.

One thing must exist before most of it can move. The core answers calls and nothing else (`native/core/src/calls.rs`). A screen also has to be told that something changed. So the core needs **events and mirrors**: one event for a burst, at most one for each frame, and small values the page can read while it draws. The rest of this chapter calls that the event channel.

| # | Unit | Dart lines | Size | Why |
| ---: | --- | ---: | :---: | --- |
| 1 | Text rules | 1,473 | M | one copy |
| 2 | Rail order and kept lists | 860 | M | one copy |
| 3 | Circle rights and roster | 1,080 | L | one copy |
| 4 | List of conversations | 1,400 | XL | speed and one copy |
| 5 | The open conversation | 1,310 | XL | speed and one copy |
| 6 | Sending | 1,030 | L | one copy |
| 7 | Later, reminders, drafts | 950 | M | another UI |
| 8 | Search over the store | 1,400 | L | another UI |
| 9 | People, links, invites | 2,490 | L | one copy |
| 10 | Sign-in flows | 1,835 | L | another UI |
| 11 | Described settings and status | 4,050 | XL | one copy |
| 12 | Digest, widgets, chat map | 1,890 | L | another UI |
| 13 | Money flows | 1,870 | L | one copy |
| 14 | Calls, marketplace, small rules | 4,010 | L | another UI |

Units 1 and 2 are whole files, but for the range in `effects.dart`; `foldTips` is named in unit 1 and not counted. The others are ranges inside larger files, added up by the readers, so they are good to about one part in ten. Units 9, 10 and 12 had no second count.

## What costs time today

Everything here runs on the UI isolate unless it says otherwise. Figures from a debug or test build are marked, because they are several times a release build's.

| Path | How often | What it costs, and how that is known | Cure without Rust |
| --- | --- | --- | --- |
| Settings search reads every page by building its widgets (`lib/ui/settings/settings.dart:761`, `:80`) | At the first letter, and again each time a linked network speaks while words are typed | The reading itself was not measured. A letter after it takes 0.15 ms (the December audit) | Keep each page's words, and read again only the page that changed |
| The conversation list builds as one piece (`lib/ui/chat/conversations.dart:1812`), and is told by comparing every chat (`:561`, `:2462`) | On most changes to any chat; 28 `setState` calls | 103 ms for one build and frame with 2,000 chats (debug test, busy Mac). There is no release figure | Partly: refresh only the ids that changed (`lib/chat/conversation_feed.dart`) |
| Reading far back in a chat (`lib/ui/chat/thread.dart:866`, `:745`) | Each step back, and each change to a chat that is held long | There is no "before" cursor. Reaching the 10,000th message takes 33 more reads and fetches 172,360 messages in all (counted) | Fold only what is new |
| Hanging reactions on messages (`lib/chat/reactions.dart:203`) | Each read | Each reaction text is compared with up to 400 messages, cleaning both texts every time. Reasoned, never measured. Measure it first | Keep the cleaned text |
| Recovery words made into keys (`lib/account/account.dart:246`, `lib/account/recovery.dart:136`) | Once when an account is made, six times when starting over (once for the new words, then `recovery.dart:136`, `:139`, `:181`, `:333` and `:334`) | For the Dart code: 108 ms median (compiled bench, quiet M5), 319 ms of thread time on a loaded Mac (`docs/reports/performance-audit-2.md:228`). The Mac app does not run it: it uses the system's own (`lib/account/apple_seed_io.dart`), which was not timed. Every other platform does | `runAside`, as `account.dart:788` already does |
| A paired computer reads its whole list for each text that comes (`lib/desktop/remote.dart:655`) | Each text | It is asked for the newest 40 and answers with all of them. Not measured | Obey the limit |
| A space's rows and marks (`lib/ui/calls/hangout_screen.dart:1382`) | Once for each batch of messages | Marks 0.69 ms at 5,000 held. The "@" list 4.9 ms for each key at 5,000 (test build) | None needed |
| Members of a space sorted by name (`hangout_screen.dart:2573`, `:2938`) | Each time the drawer builds | Each comparison may walk the messages held. Reasoned | Read each name once, as the "@" list does |
| The roster of a circle (`lib/ui/circles/new_circle.dart:745`) | 18 callers, 6 of them to find one person; the header makes it again when anyone arrives, for three faces and a count (`hangout_screen.dart:2446`) | Not measured. It matters only in very large circles | A look-up by id, and a count |
| Wallet page | As it opens. After that, each change to the profile, the friends, the address book or a balance builds the whole page again (`lib/ui/wallet/wallet_home.dart:183`) | Over one opening: 2,443 widgets built again, worst frame 705 ms, debug (`performance-audit-2.md:194`). One change to a balance was not measured | Listen more narrowly |
| Stylesheets parsed at start (`lib/appearance/accent.dart:46`) | Each start | 148,701 bytes, about 11 ms by a stand-in measurement | Make them when the app is built, as the comment in `packages/glacier/lib/src/tokens/sheet.dart:74` says is done and is not |

The palette's Messages page took 227 ms from opening to complete results over 1,667 made-up chats (a release test app on a Mac, before filters and the other pages moved, `docs/development/native-search.md` at `bacdbdd82`). How that time divides was not measured. Rows are gathered in slices of 2.6 ms (`lib/ui/command_palette/command_results.dart:743`), so gathering should not cost a frame unless one place alone takes longer than that. Ranking is in the core already.

**Speed is not a reason** to move any of these: opening a chat (its worst build was 8 to 48 ms over three runs, and that is widgets and text layout), typing (0.6 to 1.1 ms in the middle, 1.2 to 2.2 ms worst, over the same three runs of the December audit, a profile build on a Mac), scrolling, single rows, the rail, the call page, video, presence, the day's filters, and the theme's tokens. Rust draws nothing here, so it can win nothing here.

What crossing costs was measured for this audit, compiled Dart against release Rust on an M5. A hundred rows become typed Dart rows in 13 µs from packed bytes, and in 161 µs from JSON. The newest 100 messages of a chat come out of SQLite in 26 µs. A window of rows can therefore be asked for on every frame that needs it. A whole history should never cross.

## What moves into the core

Call names here are proposals. "Mirror" means a small value kept on the Dart side and changed by events.

### 1. Text rules

These decide what a message means: links, bold and code, mentions, answers, corrections, reactions, effects, tips, and which sent message a waiting one became. They come from `lib/chat/links.dart`, `message_format.dart`, `mentions.dart`, `dm_reply.dart`, `edits.dart`, `reactions.dart`, `pending_reconciliation.dart` and `effects.dart:17-206`, with `foldTips` from `lib/stardust/tips.dart`. All can be `now` calls. The page in a browser has its own copy of the core for those, so the Dart files can really be deleted.

- **Calls:** `parse(text, mentions)`, `plain`, `fold(messages)`, `reconcile(pending, before, now)`, `mention_query`, `mention_edit`, `shortcode`.
- **Host:** the time, passed in.
- **Also ends:** `MarkdownPlain.kt` (62 lines), once a notification asks the core. It lacks `__bold__` and bare `github.com` links today.
- **Must stay:** the plain words sent for a reaction, an answer, a correction, a tip and an effect, since phones without Uplink read them. An answer quotes 80 characters. Reactions and tips look back 400 messages. Corrections are folded first, then tips, then reactions (`thread.dart:874`). Mentions are start, length and id in UTF-16 units, at most 30. A waiting text expires after 2 minutes and one with files after 5, matched oldest first. Emoji are compared without U+FE0F for effects (`effects.dart:118`) and linked networks' reactions (`bareEmoji`), but as written when reaction texts are folded (`reactions.dart:226`).

### 2. Rail order and kept lists

The order and folders of the rail, and the lists an account keeps the same on every device: `lib/ui/shell/rail_order.dart`, `rail_sync.dart` and `lib/chat/kept_lists.dart`. The rail is the best first move that keeps something. It is pure logic behind a port with 15 plain tests, and it ends one of the three imports of `lib/ui` by `lib/account/shared_parts.dart` (`:34` to `:36`).

- **Calls:** `rail.get`, `rail.move`, `rail.folder`, `kept.add`, `kept.remove`. **Event:** `rail.changed`.
- **Host:** the clock, a timer, the settings store, sending to one's own devices.
- **Must stay:** the keys `rail_order` and `rail_order_sync`; the later change wins, ties by number of folders, then length, then text (`rail_sync.dart:186`); a kept list's `{v:1, inbox, removed, phones}`, with fields it does not know written back.

### 3. Circle rights and roster

Whether a person may do a thing and why not, who is in a circle and in what order, and what the circle's page says. From `access_menu.dart`, `access_commands.dart`, `role_matrix.dart`, `circle_settings.dart`, `new_circle.dart:659-913` and `hangout_screen.dart:330-521`. The answers are read while drawing, for every row, so they must be `now` calls or a mirror. A reason comes back as a code and Dart words it.

- **Calls:** `can(circle, action, on)`, `role_result`, `may_manage_role`, `roster(circle, from, count)`, `roster.person(id)`, `roster.count` with the first three faces, `circle.page`. **Event:** `roster.changed{ids}`.
- **Needs:** the circle's record, spaces, presence and friends in the core.
- **Must stay:** owner, then admins made by hand who hold no role, then everyone with a role by their highest one (an admin with a role stands by the role), then the rest, by name within each (`new_circle.dart:912`). The list with people in calls is a different list and needs its own flag.

### 4. List of conversations

One query in place of the join written in `conversations.dart:791`, the feed (`conversation_feed.dart`), the order and the hold (`list_order.dart`) and the counts kept in `shell.dart:729`. This is the piece most screens wait on, and the largest risk. It must not go before the store and the linked networks are in the core. If it did, Dart would have to send every chat across to have it sorted.

- **Queries:** `list.window(tab, find, from, count)`, `list.around(key)`, `list.keys(tab)` for Select all and next chat. **Commands:** pin, mute, archive, delete, mark read, snooze, and `look(tab, watching, touching)` for the hold.
- **Event:** `list.changed{epoch, upserts, removed, total}`. **Mirrors:** unread counts, tabs, the first window, and presence and typing apart from the rows.
- **Must stay:** pinned, then unread or held, then newest, ties by key (`list_order.dart:52`); the keys `t:`, `n:` and `s:`; a row that was pushed beats an older read; a read chat waits while older texts are still being read (`conversations.dart:834`). Sections of plugins still written in Dart need a way in.

### 5. The open conversation

Rows of one chat with their runs, days, statuses, reactions and first unread, in windows with a real cursor. Texts first (about 730 lines), then linked networks (450), then spaces (130), all on one row type.

- **Queries:** `chat.rows(id, before or around, count)`, and `chat.messages(id, before, count)` for the 17 other places that ask for messages, such as export, notes and the day's digest. **Events:** `chat.changed{inserted, changed, removed}`, `chat.play` for an effect. **Command:** `chat.read_to`.
- **Must stay:** a row keeps its key when its message is confirmed; an unchanged row is not sent again; an effect plays once; a chat is marked read only while it is in front, after the first unread has been noted (`thread.dart:893`).

### 6. Sending

Where a message goes and what happens when it fails. There are four routing tables today (`thread.dart:1051` and `:450`, `scheduled.dart:242`, and the merged chats'), and they do not agree on destinations or refusals. Write the cases out as a table before any code. The composers for linked networks add about 600 lines and spaces 130.

- **Command:** `send(chat, draft)`, answered by `accepted{chat, id}` or `refused{code}`; then `retry` and `edit`. **Events:** `sent`, `failed`.
- **Host:** the network, random bytes, files.
- **Must stay:** files go first and the caption after; a failed send never writes over words typed since; a retry sends first and deletes the old one after.

### 7. Later, reminders, drafts

Scheduled messages, snoozes, typing, most used reactions and drafts. The gain is that one next-due timer in the core can run with no Flutter engine. Two timers in Dart do it now, and only while something waits.

- **Calls:** `later.add`, `later.cancel`, `snooze.set`, `draft.save`, `typing.tell`. **Event:** `due`.
- **Must stay:** `scheduled_messages`, `snoozed` (JSON) and `reactions_used`, which is not JSON: U+001F between items, U+001E inside them, 40 at most. `lib/plugins/portable_sync.dart` carries snoozes and drafts to other devices.

### 8. Search over the store

The gain is reach, not speed. Texts on a phone are searched by their last line only. An index in the store could search everything held: 0.64 ms for the newest 60 hits among 100,000 made-up messages, measured for this audit. This takes the gathering out of `command_results.dart`, the free-standing part of the saved searches (`lib/app/command_search.dart`) and the reminders in `command_tasks.dart`.

- **Query:** `search(words, filters, limit)` with places, facets and one example hit for each. **Commands:** `saved.add`, `saved.run`. **Event:** `saved.found`.
- **Must stay:** 60 results; order by score, date, title and place; saved ids, which are a SHA-256 of what Dart's `jsonEncode` writes (`command_search.dart:10`).

### 9. People, links, invites

A person's card asks 12 singletons today. It should ask one. This also ends four copies of claiming a username and three ways to open a chat with someone. `person(id)` answers the whole card. Reading a link is split in three: what it says (`now`), a slow look-up, and the command that acts on it. Keep: one username is swapped for another in one claim, and only fields that were edited are saved.

### 10. Sign-in flows

Five account flows and one for each network are step machines inside widget classes. Each becomes `flow.start`, `flow.answer` and an event `step{flow, name, asks, problem, retry_at}`, and one screen can draw most of them. The host does the camera, web view, fingerprint, keychain and the way back from a browser. Move these late: most networks cannot be tried without a real account.

### 11. Described settings and status

Each setting becomes a described row (id, kind, value, choices, disabled reason), and one screen draws them all. That also cures the settings search. `lib/ui/settings/api_pane.dart` is drawn this way already. **The saving, 2,000 to 2,600 lines, is a guess.** Before it, replace English sentences that code compares with codes. There are eight places, among them `relay_choice.dart:55`, `add_me.dart:76` and `settings_panes.dart:1387`, and that work is Dart only. Search and links into Settings find a row by its name in the language shown (`SettingsFinder.find`, `lib/kit/settings_kit.dart:135`), so the names must come through unchanged, or both must move to ids at the same time. Row ids should equal today's `ValueKey`s, because the tests find rows by them.

### 12. Digest, widgets, chat map

`lib/ui/tldr/home_widgets.dart` has 756 lines and draws nothing. It keeps a second digest alive to write JSON for the phone's widgets. From the core it could run with the app closed. The widget's JSON stays under 600,000 characters, which is Android's limit in `GhostWidgets.kt:64`. The digest's rows and the map's model go with it. The keys `tldr_layout_v1` and `map_folds_<chat>` stay.

### 13. Money flows

The transfer form is written twice (`wallet_home.dart:1041`, `wallet_send.dart:146`). Besides `quote`, `send` and `payment.follow`, the core needs a way to take an answer in the middle of a command, because a wallet asks for approval part of the way through. The App Store build leaves the wallet out (`lib/store_build.dart`), so this unit must be possible to compile out. One id is kept for each payment until its outcome is known.

### 14. Calls, marketplace, small rules

What is left goes with the chapter it belongs to: one picture of a call (225 lines, five lists of people today), workspaces (190), pure video rules (275), marketplace submission and review (1,480), export and reports (620), start-up and notices in `shell.dart` (510), chat settings (450) and pictures (260). Who is speaking and who sits where are read each frame, so those stay in Dart or become `now` calls.

## What stays in Flutter or with the system

- All layout, painting, motion, tokens, icons and plates, and the Glacier kit.
- Text fields and carets, dragging, swiping, selection, scroll positions, and drawing the chat map.
- Navigation, keyboard shortcuts and push-to-talk (`shell.dart:958`).
- Words. The core answers with codes and values. "Yesterday", "You" and every sentence are Dart's, because translation is.
- Video renderers and stream handles. The core names a person, and the face finds their stream.
- Web views, the camera, fingerprint and PIN pages, the keychain and system prompts.
- Pictures decoded for display, and the arithmetic of fitting tiles into a box.

## Said more than once

| Rule | Copies | Where they differ, and which is right |
| --- | --- | --- |
| When a run of messages breaks | 8 places, at least 5 rules | Texts under 3 minutes and the same day (`thread.dart:2403`); network bubbles over 10 minutes, no day test (`inbox_ui.dart:899`); flat lines over 5 (`flat_line.dart:126`); a network's thread 5 whole minutes (`inbox_thread.dart:366`). The core needs switches, not one number, unless the owner picks one |
| Same number, by the last ten digits | 15 | They differ on short numbers (some need seven digits, some compare any) and on `@names`. `lib/friends/friends.dart:249` is the one to keep. Five of the 15 are in Kotlin |
| Claiming a username | 4 | Two say it must start with a letter (`add_friend_drawer.dart:148`, `username_prompt.dart:108`). The rule allows a digit first, and dots (`lib/me/me.dart:1590`). The rule is right |
| A pretend `Conversation` made to draw another kind of row | 5 | One row type ends them |
| Size in words | 9 | Four count by 1,000 (`file_kinds.dart:107`, `host_relay.dart:205`, `usage_meter.dart:17`, `sms.dart:910`) and five by 1,024 (`inbox_ui.dart:2496`, `discord_archive_view.dart:352`, `community_relays.dart:91`, `host_relay_public.dart:34`, `desk_settings.dart:155`). Joining the two groups changes what people read |
| Clock and month words | about 11 and 10 | Three clock rules. Dart tidying only |
| Friends found by username | 2 | `profile.dart:467` and `username_friends.dart:47` both list who asked and who was asked. The first also adds and lists friends and shows paid requests, which the second leaves to Messages, so joining them changes what one of them shows |
| Matching commands | 2 | Glacier's `matchCommands` and the core's; `test/app/finding_test.dart` holds them equal |

Four pairs that look like copies are not: plan changes on the dashboard and in the widget, the two picture caches, the transcript drawings, and the guards on paid circles. Do not join them.

## Can go today

Each name below was searched for across `lib`, `packages` and `test`. Outside its own file, only tests use it (two are also named in a comment, one in an export line). Tests of the thing itself go with it. Some tests cover something that stays and only use the name to get there, and those must be changed, not deleted: `test/voice/space_groups_test.dart:60`, `test/themes_test.dart:520`, `test/circles/circles_screens_test.dart:199`, `test/ui/people/profile_bubble_test.dart:15` and `test/voice/perf_audit6_calls2_test.dart:1180` among them.

| What | Where | Lines |
| --- | --- | ---: |
| Density selector | `packages/glacier/lib/src/components/density_selector.dart` | 506 |
| The old invite sheet. `showCircleInvite` opens another drawer now | `lib/ui/circles/circle_invite.dart:45-330` | 286 |
| Texture pack hub page | `lib/ui/look/resource_packs_ui.dart:50-162` | 113 |
| Pack gift notice, which nothing calls | `lib/ui/look/pack_gift.dart` | 91 |
| `VoiceRow`, `copyInvite` | `lib/ui/calls/voice_screen.dart:1190-1274`, `:227-231` | 90 |
| `relayHostSections` | `lib/ui/network/relay_host_section.dart:22-69` | 48 |
| `PluginsEntry` | `lib/ui/plugins_page/plugins_page.dart:1022-1062` | 41 |
| `SignUpFilled` | `lib/ui/account/sign_up_from.dart:249-284` | 36 |
| The rail without an order, and its feedback ring | `lib/ui/shell/nav_rail.dart:408-433`, `:450`, `:463` | 32 |
| `TalkingLine` | `lib/ui/look/ripple_avatar.dart:138-162` | 25 |
| Small ones: the unused half of `chatBelow`, `CircleSettingsScreen`, `claudeStatusWords`, `ConversationFeed.has`, `drawsLines`, `flipIcon`, `onCallPage` | several files | about 46 |

That is about 1,310 lines. Two larger groups wait on an answer from the owner:

- **Plate art that only tests draw.** The app makes plates with two or three of the drawn pieces (`PlateSig.holo`, `fairy`, `dragonfly`). The four `name_tag_art_*.dart` files (2,032 lines), the switch that reaches them (96) and the sample sets of frames (`name_tag_avatar_frames.dart:1086-2135`, `name_tag_profile_frames.dart:465-876` and `:1053-1152`, about 1,560) are drawn by nothing else. The second reader, counting further, reached 5,990.
- **Dial-Up.** The look is retired. No stylesheet of the app sets `--app-chrome-style`: only tests do, and a person could in Custom CSS (`lib/appearance/custom_css.dart`), which takes any variable. Yet 93 files still ask about it, on 254 lines. `lib/ui/dialup` is 999 lines, and `message_line.dart` serves nothing else.

Three small tidies need no Rust either. In an open space the box to write in is given its buttons only as `ends`, which `ComposerBox` shows while the box is empty (`open_space_view.dart:505`, `composer_box.dart:80`), so by reading there is never a Send button there. Members in circle settings are all built at once in one column (`circle_settings.dart:456`) and should be made as they scroll into view. One helper for busy, problem and finally would save about 240 lines across people, circles and account pages, and would give every screen the shape a command to the core needs.

## In a browser

All of this runs on the page's one thread there. A `now` call runs in the page and an `aside` call in a worker (`native/core/dart/lib/src/door_web.dart`), and the core is open before the first screen (`lib/web/app.dart:168`). Two rules follow. Text rules and permission answers can be asked while drawing on every platform. Anything that keeps something lives in the worker, so the page must be sent a mirror and cannot ask for it in the same frame.

A browser holds 300 messages of a space, not 5,000. It has no linked networks, contacts, texts, app lock, relay hosting or routes, so units 6, 10 and 11 are smaller there. Making keys from recovery words runs on the page too, and `runAside` does not help it. An `aside` call would.

## How it would be tested

There are 374 test files under `test/ui`. Most build a widget over a faked `Sms.calls` and still hold after a move, if a fake core can answer `rows` and `list.window`. The pure rules have plain tests that become vectors read by both sides: about 100 cases for the text rules, 322 lines for the list's order, 276 for saved searches, and 15 cases for the rail. `perf_audit6_circleside_test.dart:378` has a slow, plain roster to compare the real one with.

The pattern exists already in `native/core/fixtures/search_v1.json`, `test/*_vectors.json` and `test/vectors/`. Write the vectors from the Dart code before touching it, in this order: folding, runs and days, list order, roster order, permissions.

Two things are missing: a clock in the core that a test can set, and counts of events to replace the counters some tests read (`HangoutChat.rowPasses`, `spaceNameVisits`). `perf_audit6_list2_test` reads the source of `lib/sms.dart` as text and will break at any move.

## Not looked at

- No figure comes from a real phone, Windows or Linux. There is no release figure for the conversation list, and folding reactions was never timed.
- `effects.dart:421-1086`, the painters in motion, orbit and Glacier, and the strokes of the plates were not read closely.
- The second reader did not recount units 9, 10 and 12, the network composers, or chat and group settings.
- The Discord cloner's screens, the group drawer and the Google Messages setup rules were only skimmed.
- Whether the design repository holds the plate art was not checked.
- The lines that would be gone for good are estimates. Some Dart stays to ask and to listen.
