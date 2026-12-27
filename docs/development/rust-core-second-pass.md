# The second pass: what is still decided in Dart

All 49 parts came in on the evening of 26 December 2026. A count that night: 124,000 lines of Dart outside `lib/ui` draw nothing, and many of them still decide. In some files the core has the rules and the Dart kept its own. This pass ends that. It is a temporary page.

## What may stay in Dart

Drawing, moving, words and their translations, and thin adapters: a file handle, a socket, a permission, a key store, a camera, a notification, a window, a call into a platform's library. An adapter does what the core tells it and reports what happened. It has no rules, keeps no state of its own beyond its handle, and doesn't try again by itself.

Everything else goes: what to do next, what is allowed, order, merging, counting, limits, waiting and trying again, parsing, what is written to disk and in which form, what a network's answer means.

## How to work

1. **What fails goes first.** Claude runs every suite and hands each chat the list of its folders. Mend the code when the code is wrong, the test only where it asks for something that moved. Say which it was. Never make a test ask for less.
2. Then take your files below, the most decisions first. Read the Dart whole. Where the core has the rule, call it and delete the Dart. Where it hasn't, move it: with recordings of what the Dart answers today, taken before you change it.
3. **Test what you touch.** `flutter test` builds the core quickly since tonight: under three minutes the first time in a clone, half a minute after a change. `/private/tmp/uplink-seed/build flutter test --no-pub -j 2 test/voice`, for your folders only, never the whole suite.
4. **Check the bindings too:** `dart analyze native/core/dart`. The app's analysis never looks in there, and two clashing names had kept the whole app from compiling.
5. Bring work in by turns, as before (`/private/tmp/uplink-seed/TURNS.md`), several files at once.
6. What the released 0.16.6 wrote must be read as it is, and what goes over the wire keeps its form.
7. READY as before: the commits, how many lines of Dart went, what stayed and why, TO TEST.

## Who has what

The numbers are decisions in Dart, and calls into the core, by file.

| Chat | Folders in `lib` | Look first at |
| --- | --- | --- |
| Core | `voice`, `claude`, `topics`, `relay_host`, `work`, `discord_clone`, `notes`, `desktop/updates.dart` | `claude/claude_browser.dart` (549, 7), `voice/channels.dart` (384, 9), `voice/spotify.dart` (350, 1), `relay_host/relay_host_io.dart` (344, 0), `voice/hangout.dart` (343, 45), `topics/topic_suggestions.dart` (241, 0), `voice/voice.dart` (230, 32), `topics/followed_topics.dart` (160, 3), `claude/claude_network.dart` (164, 0), `claude/claude_runner.dart` (155, 7), `topics/chat_map_warmup.dart` (134, 0) |
| Core 2 | `inbox`, `account`, `friends`, `agents`, `vault`, `wallet`, `stardust`, `net` without `net/p2p` | `inbox/account_helper.dart` (394, 33), `inbox/teams.dart` (276, 0), `inbox/google_chat.dart` (247, 0), `net/net.dart` (231, 9), `friends/buddies.dart` (215, 5), `account/account.dart` (209, 27), `inbox/linked_account.dart` (158, 24), `inbox/merged_chats.dart` (149, 3), `account/shared_parts.dart` (115, 3), `agents/agents.dart` (115, 9) |
| Core 3 | `me`, `standalone`, `app`, `chat`, `invites`, `appearance`, `app_lock`, `kit`, `changelog.dart`, and the rules inside `ui` for settings, one open chat, the account and notices | `changelog.dart` (304, 0), `ui/settings/settings_panes.dart` (237, 1), `me/me.dart` (225, 30), `standalone/standalone.dart` (138, 4), `chat/kept_lists.dart` (107, 0) |
| Core 4 | `circles`, `net/p2p`, `vpn`, `market`, `api`, `games`, `mcp_images`, `web`, and the rules inside `ui` for circles, spaces and the shop | `circles/circles.dart` (241, 20), `net/p2p/node_ffi_io.dart` (223, 6), `circles/claude_fix.dart` (165, 14), `circles/blend.dart` (125, 9), `market/market_state.dart` (116, 3) |
| Core 5 | `tldr`, `files`, `drop`, `sms.dart`, `desktop` without `updates.dart`, `plugins`, `packs`, `ai`, `perf`, `gm`, `analytics`, and the rules inside `ui` for the command palette, plugins and files | `tldr/tldr.dart` (465, 4), `sms.dart` (415, 0), `desktop/remote.dart` (347, 4), `files/files_store.dart` (320, 14), `files/folder_sync.dart` (261, 2), `plugins/pack/installed.dart` (238, 3), `desktop/link/link.dart` (229, 1), `plugins/list.dart` (194, 1), `desktop/private_file_writer.dart` (191, 0), `tldr/tldr_week.dart` (175, 1), `ui/command_palette/command_filters.dart` (161, 4), `files/file_stream.dart` (159, 5) |

A file not named here belongs to the chat that has its folder. The list is where to look first, and a low number of calls is a hint and no proof: `changelog.dart` may be mostly words.
