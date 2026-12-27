# Other apps' chats

This part brings a person's chats from other apps (Telegram, Signal, WhatsApp, Matrix, Messenger, Instagram, Discord, X and Slack) into Uplink's list, keeps a copy on the device, and joins one person's chats across apps into a single row. It is 20,392 lines of Dart in 41 files under `lib/inbox` (`wc -l`, leaving out `discord_voice.dart`, which belongs with calls). At most 16,777 of those lines could leave Dart. Another 3,503 run in no release, and 112 stay. The most useful thing to know is that **speed is not the main reason to move this part**. The programs that talk to the other apps are already outside Dart, and only one or two hot paths here would gain much from Rust. The reasons are that the same client is written four times, that a new screen would otherwise have to write all of it again, and that the chats should be rows in a database and not one JSON file a network.

The core as it stands answers calls. It has no events out, no database, no settings, no child programs and no network. Every unit below except the first needs at least one of those, so this part comes after them.

| # | Unit | Dart lines | Old lines that go | Why | Size | Must be in the core first |
| --- | --- | ---: | ---: | --- | --- | --- |
| 1 | Message rules | 327 | 369 | One copy | S | nothing |
| 2 | Helper client | 1,271 | 1,271 | One copy | M | events out of the core |
| 3 | Linked chat store | 492 | 267 | Speed and one copy | L | the row store |
| 4 | Account helper model | 5,835 | 5,835 | Another UI | XL | 2, 3, settings |
| 5 | Signal, WhatsApp, Matrix | 2,983 | 2,983 | Speed and one copy | L | 2, 3, 4 |
| 6 | Alerts and Human check | 706 | 706 | Another UI | M | 4, 5, settings |
| 7 | Telegram | 2,580 | 2,580 | Another UI | XL | 3, 4, settings |
| 8 | Sign-in sync | 606 | 606 | Another UI | M | 4, the account record |
| 9 | Merged chats | 973 | 973 | Another UI | M | 4, 5, 7, texts, friends |
| 10 | Helper store | 282 | 248 | Another UI | S | an HTTP client |
| 11 | Registry and people | 722 | 722 | Another UI | S | all of the above |

No line is counted in two units, and the Dart column adds up to 16,777. "Old lines that go" counts Dart taken out, second copies included. It does not subtract the thin Dart layer that will be written over the core, whose size nobody has worked out.

## What costs time today

"Measured" below means a number somebody took. "Read" means it follows from the code and nobody has timed it. No phone has been timed for any of it. The shares of busy samples come from the installed 0.15.14 on one busy account's Mac, sampled for the speed audit. Compiled figures are from an Apple M5 unless said otherwise.

| Path | Thread | How often | Cost | How known |
| --- | --- | --- | --- | --- |
| Signal, WhatsApp and Matrix copy everything they keep so that it can be written (`lib/inbox/kept_writer.dart:117-145`) | UI, in one piece. JSON and the file are on another isolate | two seconds after the last change, at most ten after the first | about the cost of encoding the lot at 12 MB (313 ms against 321), half of it at 2.5 to 6 MB, a fifth at 0.6 MB | Measured, compiled, busy Mac |
| Messages of a chat made again for whoever reads them (`account_helper.dart:2315`, `signal.dart:777`) | UI | each change in a chat being read. A newly learned name drops every chat's | 25% and 14% of the UI thread's busy samples in two windows, for the summary's recount alone | Measured in 0.15.14, before today's memos. No whole-app profile since |
| Telegram's whole list made and sorted for one event | UI | each event | 12% of busy samples in one window, and the Human check's look over every chat another 10% | Same profile, same caution: both have been cut since |
| Account helpers write the whole of `chats.json` (`account_helper.dart:3582-3692`) | UI, in turns of 32 KB above 1,000 messages | as the first row | 6.8 MB for 200 chats of 200. 0.9 to 1.1 s in a debug test on a loaded machine, 3.2 in one run of four; about 0.2 s compiled is a guess | Size measured. No frame is held up: the cost is battery |
| WhatsApp's first link: one event a name and one a chat (`whatsapp.dart:516-520`, `:570-588`) | UI | once a link | every event tells every listener, and the list is sorted again each time | Read |
| Opening a Matrix room puts a page of 30 in one by one (`matrix.dart:775-794`) | UI | each opening | 30 searches, 30 sorts and 30 tellings, then one for each reaction | Read |
| A linked person's chat copies all its members' messages (`merged_chats.dart:362-398`) | UI | each change in one of them | the length of the chats | Read. The sort is in the core already |

**The first row.** Signal and WhatsApp keep all history with no limit, so the copy grows for ever, and copying is what Dart must do to hand work to another isolate. Rust with a file would not cure it. Rows would: writing one message as its own SQLite transaction (write-ahead log, `synchronous=normal`, so not flushed to the disk each time) took 47 µs at best and 147 µs at the median, and the newest 100 of a chat came back in 26 µs, out of 100,000 messages with a search index (measured for this audit, compiled, quiet Mac). One record a chat in Dart would cure most of it too, and is a sensible first step. For most accounts the file is small and the copy is not felt.

**Two of these want a small change in Dart and no Rust.** WhatsApp should gather its tellings for 40 ms while history arrives, as Telegram does (`telegram.dart:983-1003`). Matrix should put a page in at once, sort once and tell once.

**Where speed is not a reason.**

- Decoding the helpers' JSON lines on the UI isolate. 100 rows take 0.16 ms and 1,000 take 1.6 ms (measured, compiled). Packed records are 12 times quicker, but live messages come one at a time.
- Reading the kept file at start. From 64 KB it already happens on another isolate (`kept_writer.dart:27-62`).
- Alerts, scam patterns, looking up people, Telegram's single messages and its download progress. All are small.
- Checking a helper's hash, after a download and before every start. On this branch it already goes through the core on every system that has helpers, and the Dart and Swift copies are gone.

## What moves into the core

### 1. Message rules

Three pure pieces: the patterns that mark a message as a scam (`scams.dart`, 128 lines), reading a pasted cookie header (`cookie_paste.dart`, 75), and the Human check's question and marking (`human_check.dart:62-185`, 124). Calls: `scam_of(text, …)`, `cookies_from(text)`, `check_question(…)`, `check_passes(…)`, all answered at once. The host gives nothing. The second cookie parser in `lib/gm/google_signin.dart:18-59` ends with it, 42 lines.

Two things to watch. `scams.dart:36-37` marks the edges of a word with look-behind and look-ahead. Rust's `regex` crate has neither, so every pattern built on them needs another way to say it. And the Human check must ask and judge exactly as it does now, so what it does is fixed in a vector file before anything moves. `threads.dart` (133 lines) looks as pure, but takes message objects, so it moves with unit 4.

### 2. Helper client

It starts a helper program, writes `{id, op, …}` lines to it, matches `{id, ok, result}` answers that come in any order, passes on lines with `ev`, and starts the program again when it ends. It replaces `helper_start.dart` (174), `helper_watch.dart` (116) and the same members in four adapters: `signal.dart` 245, `whatsapp.dart` 232, `matrix.dart` 245, `account_helper.dart` 259. Google Messages on a computer has a fifth of about 110 lines (`lib/desktop/gm_web.dart:90-200`), which can follow.

Commands `helper_start(service, folder, program)`, `helper_ask(service, op, args)`, `helper_stop`. Events `helper_said`, `helper_up`, `helper_ended(trouble)`. From the host: the program's path until unit 10 is in, the app's folders, the keystore entry that unlocks kept files, and on Android the way of starting a program through the system's linker.

What must stay:

- `id` is written last, so no argument can take its place (`account_helper.dart:3718-3732`). A line to a helper is at most 8 MB.
- How long each request may take: 190, 90 or 30 s for account helpers, 190, 75 or 30 for the other three.
- Nothing is awaited between starting a program and listening to it. A kept file of 64 KB or more is read before the start, a smaller one in the same turn as the listening begins.
- Restarts after 1, 2, 4 up to 60 s for ten ends, then every ten minutes. The person is told after three, and five minutes up clears the count (`helper_watch.dart:26-39`).
- A sign-out the last helper never heard goes out before anything else.
- The format of what is sealed on disk, which Go writes and Dart opens (`helper_start.dart:102-166`).

### 3. Linked chat store

One table of chats, one of messages and one of people for all networks, in place of a `chats.json` each. It replaces the keeping code in the four adapters (182, 26, 25 and 34 lines) and `kept_writer.dart` (225). That last file cannot go with this unit, because Telegram's kept edits (`telegram.dart:1224`) and the files space's log (`lib/files/files_store.dart:2104`) use it too.

Commands `put_messages`, `edit_message`, `remove_message`, `put_people`, `forget(network)`. Queries `chats(network)`, `messages(chat, before, limit)`, `messages_since(network, time)`, `message(chat, id)`. Event `chat_changed(network, chat)`. The host gives a folder.

What must stay:

- What is kept: the newest 400 a chat for account helpers and 200 a room for Matrix, everything for Signal and WhatsApp. Signal's and WhatsApp's `load` is empty (`signal.dart:899`, `whatsapp.dart:829`), so the store is all the history there is.
- Whether `chats.json` exists also settles a Signal switch that was never set (`signal.dart:204`, `inbox.dart:149-165`). That test needs another home.
- The names of files already downloaded must carry over with the chats, or every one is fetched again. The import should bring them in a table.
- Nothing from before a sign-out may land after it.
- An older Uplink reads `chats.json`. Whether the new one goes on writing it for a release, so that a person can go back, is the owner's choice.

The order should be the networks that can send their messages again first, and Signal and WhatsApp last, though those two gain most.

A window of messages for the open chat is not enough. 25 places in 12 files outside `lib/inbox` read a chat's whole list (counted): nine in `lib/ui/inbox/inbox_ui.dart`, and also the summaries, followed topics, the chat map, the command palette, the workspace pages, the plugin door and the local API. Each needs a query of its own, or it copies the whole chat across the border and the gain is lost.

### 4. Account helper model

What Messenger, Instagram, X, Slack and Discord have in common: chats, messages, sending with an echo, edits, reactions, threads, workspaces and their channels, roles, directories and recaps. From `account_helper.dart` (3,393 lines after units 2 and 3), `inbox_network.dart` (875), `inbox_models.dart` (592), `workspaces.dart` (460), `workspace_layout.dart` (270), `threads.dart` (133) and `recap_history.dart` (112). In order: X, Messenger and Instagram, then Slack, then Discord.

Commands are the abilities screens use now (`send`, `reply`, `edit`, `react`, `delete`, `mark_read`, `archive`, `pin`, `mute`, `block`, `open_thread`, `load_older`). Queries are chat rows, a page of messages, workspaces and their channels. Events say which chat changed, and with what.

What must stay:

- The kept lists under `inbox_<id>_archived`, `_pinned`, `_muted` and their like, joined by U+001F, and the workspace switches, since they sync with other devices on older versions.
- `listed_at` and `read_at`, Slack receipts that never go back, and echoes, which Slack and Discord match by id and never by text, while Messenger, Instagram and X still match by text (`account_helper.dart:1560-1570`).
- An answer asked for before a sign-out or before a team was dropped is thrown away.
- When files went and the caption did not, only the caption is tried again.

The model reaches further than its files: the plugins' workspace access, voice events for Discord calls, the Discord cloner, recaps, and `onlineInUplink`. Some answers are English words the screen translates ("Photo", "Voice message"). The core should give a code, and Flutter the words.

### 5. Signal, WhatsApp and Matrix

2,983 lines are left of the three once units 2 and 3 have taken their share. They become three small translators from a helper's events into unit 4's model, and Matrix goes first. How much of the 2,983 is shared with unit 4 is not settled: one reader put the shared event handling at about 500 lines, the other could not confirm it.

Rules that are easy to lose: a Signal message is known by its time and writer, and earlier wordings stay under `versions`. A Matrix edit counts only from the message's own writer. A decrypted Matrix message takes its old row's place. A Matrix echo may arrive before the send is answered. Matrix's browser sign-in needs a listener on this machine for one visit, which belongs in the core with it.

### 6. Alerts and the Human check

Which message deserves a notification (`alerts.dart`, 160) and which new chats are held back while a question is answered (`human_check.dart`, the other 546). The Human check looks before the alerts do, and that order must stay. Event `alert(key, title, body, count)` and `alert_gone(key)`. Keys keep their form, `network:chat`, then U+001E and the message, then U+001F and the thread. The host says whether the app is in front and which chat shows, and draws the notification. The clock comes from the host, so a test can turn it.

### 7. Telegram

TDLib is a C++ library that Dart loads and drives with JSON. The core would load the same library and call the same functions. From `telegram.dart` (2,114), `td_json_io.dart` (199), `td_json.dart` (14), the browser's empty stand-in (11) and `telegram_approval.dart` (242), which drives Telegram's sign-in through `telegram.dart` (`:142`, `:154-157`) and so moves with it.

What must stay: one receiver in a process, a wait for `authorizationStateClosed` before the next client, no phone-number step after a login link until the client is made anew (`telegram.dart:250-259`), offsets in UTF-16 units, no channel posts kept, and the 40 ms gathering while a direct read sees everything. The host gives the API id and hash, the folder and the library's path. It gains no speed worth naming.

### 8. Sign-in sync

Carries a web sign-in made on one device to the others through the account's own record (`curl_sync.dart` 526, `synced_sign_in.dart` 80). It needs the account record and unit 4. The record's version, its field names, the rule that an unknown version is left alone, the reading of the record before each write, and the retries after 5 min, 30 min, 3 h and 20 h all stay. Older versions read the same record.

### 9. Merged chats

Which addresses are one person (`chat_links.dart`, 169) and one row made of their chats (`merged_chats.dart`, 804). It needs texts and friends in the core as well as every network, so it comes late. In the store it is a query over several chats, which ends the copying named above. The setting `inbox_links` keeps its form: newest wins, a tie goes to the larger value, times only go up. A message to a username is never sent as a plain text when the Uplink route fails.

### 10. Helper store

Finds, downloads, checks and removes helper programs (`helper_store.dart`, 248). The table of pins (`helper_pins.g.dart`, 34) would be written in Rust by the same release tool. Nothing waits on it: until it moves, Dart can give unit 2 a path.

### 11. Registry and people

The list of networks and their switches (`inbox.dart`, 246), the people one can write to (`people.dart`, 209) and finding them (`contact_search.dart`, 267). It is last because `Inbox.instance` is named 137 times, on 131 lines in 47 files, and those go one by one as their screens move to queries.

## What stays in Flutter or with the system

- **The screens** in `lib/ui/inbox`, 3,925 lines in `inbox_ui.dart` alone, and every translated word.
- **Sign-in in a web view** (`sign_in_page.dart`, 112 lines, and the Swift behind it). A page and its cookies belong to the system's browser view.
- **Notifications, the keystore, phone contacts, opening an address, and Android's service** that keeps the app alive. The core asks, the host does.
- **The Go helpers.** 33,512 lines without tests or the vendored voice code. They stand on Go libraries for each network, and rewriting those in Rust would be a project of its own with no gain measured. Most of their code is AGPL and the app is MIT, so they stay programs of their own and are never linked into the core.
- **TDLib**, for the same reason.
- **Discord voice** (`discord_voice.dart`, 422), covered with calls.
- **What no release runs**, until the owner decides: Bluesky 440, Mastodon 428, Teams 933, Google Chat 954, the runtime those two share 538, Discord's browser sign-in 210. Porting 3,503 lines nobody can use would be waste.

## Came after this chapter

Main gained sign-ins that reach every device, and checks of each connection, as this was being written (`1eeabddc1`, 25 December 2026). It is not released, and nobody has tried it with a real account yet. How it works is in [sign-ins on every device](../../app/sign-ins-on-every-device.md) and [connection checks](../../app/connection-checks.md). The lines below are whole files, and the table above does not count them again.

| Logic with no screen in it | Lines | Goes with |
| --- | ---: | --- |
| Whether a device takes a sign-in the account keeps (`sign_in_rules.dart`). Its cases are in `test/sign_in_vectors.json`, which any copy is held to | 90 | Unit 8 |
| Joining the kept sign-ins of several devices (`curl_sync.dart`, `synced_sign_in.dart`) | 622 | Unit 8 |
| Which plugins are on, on every device (`lib/plugins/plugin_sync.dart`) | 664 | Unit 8, whose rules ask it who switched what, and when |
| Two exchanges between an account's own devices: Telegram's approval, and a code drawn on the computer (`telegram_approval.dart`, `code_on_computer.dart`) | 520 | Unit 8. The first was in unit 7 |
| When a network is asked whether it answers, and when its connection is begun afresh (`connection_check.dart`, `helper_watch.dart`) | 494 | Unit 2 |

The names `curl_*` and `tg_in_on` among the app's choices are what released phones hold, so they are read as they are.

## Said more than once

| What | Where | Which is right |
| --- | --- | --- |
| Starting, asking, ending and restarting a helper | Signal, WhatsApp, Matrix, account helpers, `gm_web.dart` | Account helpers. It alone of the four starts once however often it is asked, and writes `id` last |
| Writing `chats.json` | Turns on the UI isolate, or a copy to another | Neither. Rows |
| File type from an ending | `signal.dart:938`, `whatsapp.dart:843`, `matrix.dart:933`, `account_helper.dart:2091`, and back again at `:3316` | A single table. WhatsApp's knows most about voice notes |
| Counting reactions | `signalReactions`, `matrixReactions`, `account_helper.dart:1630`, `teams.dart:572` | The account helpers'. Where a person may give several reactions, it treats an emoji with and without its colour mark as one |
| A message copied field by field | three places in `telegram.dart`, Teams, Google Chat, `merged_chats.dart` | One `copyWith`, or none once rows come from the core |
| Reading pasted cookies | `cookie_paste.dart`, `google_signin.dart:18-59` | The first. It takes quotes off values and allows escaped ones |
| A phone number's last ten digits as a key | `people.dart:67` and several others | One function in the core |
| Go files copied into each helper | the shared files under `native/bridges` | Identical, held so by `native/bridges/tool/same.sh`. Each helper is a module of its own, so the copies stay |

Of the 259 lines for a helper's life in `account_helper.dart`, 210 are code, and between 140 and 165 of those are also in each of the other three (compared by line). One copy would save about 450 lines of code.

## Can go today

About 29 lines, each checked by searching `lib`, `test` and `tool`.

- `matrix.dart:609-615`, `declineInvite`, 7 lines: no screen calls it, one test does.
- `matrix.dart:1073-1075`, a `deleteChat` that only calls the one it replaces, 3 lines with its note.
- `telegram.dart:1436` and `:1569`, `_filesAsked`: written, never read.
- `scams.dart:19`, `:22-23` and `:125`, `coldOnly`: no pattern sets it.
- `InboxNetwork.official` and `Inbox.official`, about 14 lines in `inbox_network.dart`, `inbox.dart` and `inbox_ui.dart:2115-2131`: always false and always empty since every network became a plugin. Two test files name them, and one says the mechanism was kept on purpose (`test/inbox/inbox_plugins_test.dart:13-16`), so taking it out is the owner's choice.

`linkedInService` looks dead and is not: it clears what an old version left (`inbox.dart:138-141`).

## In a browser

There are no networks in a browser or in the App Store build (`inbox.dart:45`). An iPhone built any other way lists them but has no helper to run (`helper_store.dart:82-88`). The merged row still works there for texts and friends, so chat links, merged chats, threads, the scam patterns and joining people run on the page's own thread, and units 1 and 9 must build for wasm. The helper client, the helper store and Telegram should be left out of the wasm build by target, which also keeps the page's download small. The linked store has nothing to hold in a page.

Which helper runs where also bounds the work. Signal, WhatsApp, Matrix and Telegram have a published helper for Apple silicon Macs and Android only (`helper_pins.g.dart`, `tool/lib/android_helpers.mjs:7`). Windows and Linux have the other five networks and Google Messages. An Intel Mac has Discord, Slack and Google Messages.

## How it would be tested

`test/inbox` holds 60 files and 22,479 lines (counted). Across all of `test`, 43 files make an `AccountHelper`, 13 of them in that folder. The stand-ins speak the real lines, `FakeHelper` a helper's and `FakeTd` TDLib's, which is the best thing in this area to build on.

- **Vectors, shared by Dart now and Rust later:** scams, threads, people, kept lists and links, mentions, reactions, pasted cookies and the Human check. None of these has a vector file yet, and each has Dart tests to make one from.
- **Transcripts:** lines in, lines out, rows expected, one file a network, taken from today's tests. The old and new code can both be run over them.
- **A made-up helper and a made-up clock** for unit 2, from the 23 tests of `helper_watch.dart` and those beside it.
- **Import:** a folder of `chats.json` files as each version wrote them, compared row by row after the import.
- The tests that count Dart objects made (`perf_audit6_*`) will have to be rewritten as counts of rows sent.

No test signs in to a real account, so each network needs a hand check on a Mac and an Android phone before release.

## Not looked at

- Most of the Go helpers' code, beyond their size, their copies and the few places named here.
- The bodies of Bluesky, Mastodon, Teams, Google Chat and Discord voice in full, and the Swift sign-in page.
- The screens, beyond who reads what from the networks.
- The four adapters' event handling line by line, which is why the shared size in unit 5 is open.
- Any phone. Nothing was built or run for this chapter, and every timing comes from a Mac.
