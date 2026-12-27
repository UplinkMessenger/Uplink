# What a device keeps: the store, texts and Android's own copy

This part is what stays when the app closes: conversations with friends by username, read marks, drafts, the choices, the small files beside them, and on Android everything around the phone's own texts. The readers covered 29,943 lines: 4,508 of Dart in `lib/standalone/`, 18,600 of Kotlin in 77 files under `android/app/src/main/kotlin/com/infamousvague/ghostmessaging/` (`K/` below), and 6,835 of Dart that work with them (`lib/sms.dart`, the choices, the private files, the computer's caches, Google Messages on a computer). The thirteen units below replace about 10,740 of those lines, counted by file and line range: 6,805 of Dart and 3,935 of Kotlin. About 9,610 of them would go, which is a judgement; the rest stays to carry calls.

The most useful thing to know is that almost nothing here is slow because it is Dart. What costs is the shape of the file. On an iPhone, on a computer with no phone and in a browser, conversations, friends and choices are one JSON record, so one new message writes all of it. On Android and on a paired computer the conversations have a file of their own, and one new message writes all of that. A table with rows cures that in any language. Rust is right because the same rules have to serve Flutter, Android with no screen, widgets and any later face.

| # | Unit | Size | Lines it replaces | Lines gone (estimate) | Why |
| --- | --- | --- | --- | --- | --- |
| 1 | Text rules | M | 1,084 | 1,000 | One copy |
| 2 | Private files | M | 1,207 | 1,000 | One copy |
| 3 | Conversation rules | L | 1,829 | 1,700 | Another UI |
| 4 | Database and import | XL | 1,337 | 1,300 | Speed and one copy |
| 5 | Phone and paired chats | M | 293 | 290 | Speed and one copy |
| 6 | Choices | M | 222 | 200 | Another UI |
| 7 | Android's own marks | M | 480 | 380 | Another UI |
| 8 | Google Messages connector | L | 1,684 | 1,450 | One copy |
| 9 | Picture-message state | M | 318 | 250 | Another UI |
| 10 | Typed calls | L | 1,091 | 1,090 | Another UI |
| 11 | Friends without Flutter | XL | 546 | 400 | Speed and one copy |
| 12 | Group and friend records | M | 317 | 270 | Another UI |
| 13 | List and chat pages | L | 332 | 280 | Another UI |

"Lines it replaces" is counted by range. "Lines gone" is a judgement: some Kotlin stays to carry calls. Other chapters name some of these files too: desktop (`lib/desktop/profile.dart`, `own_calls.dart`, `gm_web.dart`), friends (`K/Groups.kt`) and settings (`lib/app_state.dart`). Add them once.

## What costs time today

Nobody has timed this on a phone or in a browser. The figures are from tests, a Mac, or counting. Worst first.

| Path | Where it runs | How often | Cost | How it is known |
| --- | --- | --- | --- | --- |
| Whole record for one message | Worker from 256 KB; the UI isolate copies the choices and packed pages first | Each message, sending state and read mark | Ten messages: 11 whole records, 22,162,087 bytes, beside a 2 MB record | Measured, `test/standalone/perf_audit6_store_test.dart:252-271` |
| Whole record for a draft | As above | Half a second after typing stops (`lib/ui/chat/thread.dart:523`, `lib/standalone/chats.dart:1079`) | 2,340 KB written in the three seconds of typing 60 letters, against 28 KB for scrolling the same chat | Measured, the speed audit's run of the whole app on a Mac; that the draft wrote it is read from the code |
| Whole record in a browser | The page's own thread, then WebCrypto | Every choice and message | One message beside ten full rooms makes 124,936 characters into JSON again | Counted, same test, `store5`; never timed |
| Reading friends' chats at start, Android and paired computers | UI isolate, before the first page | Each start | About 22 ms for 50,000 messages, for decoding alone | A guess: 111 µs to unpack and read one kept page of 256 in a Mac's test runner, times 196 pages. The start reads plain JSON instead, and packs the pages afterwards, which is not in the figure |
| Saving those chats | Text made on the UI isolate under 1,000 rows, by a worker above; UTF-8 on the UI isolate at any size (`lib/standalone/overlay.dart:90-108`) | Each change | The whole file | Read in the code, not timed |
| The choices on a paired computer | Worker from 256 KB | Each batch of changes | 300 messages write 6,312,818 bytes, all choices twice | Measured, `test/desktop/perf_audit6_seen_test.dart:598` |
| Google Messages' unread counts | Background | Each reading of the list | A `COUNT(*)` through every kept message of every conversation (`K/GmBridge.kt:680`) | Read in the code |
| Drafts opened twice for one lot of the list | Background, Android's Keystore | Each lot (`K/Store.kt:260` and `:414`) | One Keystore call for each draft, doubled | Read in the code |
| A notification from Google Messages | Android's main thread (`K/GmBridge.kt:997`) | Each one | SQLite, the provider and a copy of the picture | Read in the code |
| Starting the whole app to open one held message | A Flutter engine with no screen (`K/HubPeek.kt`, `K/Screenless.kt`) | A closed phone's messages | The relay is reached about three seconds after a cold start on an emulator, by the comment at `K/HubPeek.kt:251` | Not timed |

**The whole record.** `_queueWrite` (`lib/standalone/standalone.dart:389`) writes all choices, friends and conversations. `Bookkeeping` keeps room cursors and what was read in spaces out of this, but not a message, and not how far a friend's conversation is read. The 2 MB measured is a made-up choice, not history, so growth with history is reasoned, not measured. The cost is mostly disk and battery; no dropped frame has been traced to it.

**The start.** `standalone.json` is already read by the core (`restore_history`), but `username_chats.json` on Android and `own/chats.json` on a paired computer are still decoded on the UI isolate (`overlay.dart:62`). Their conversations have the same shape. The core's reader needs one small change, to take a file with no choices or friends in it (`Record` in `native/core/src/history/restore.rs`).

**The choices.** One real computer in daily use held 656 choices, 2.4 MB, in 0.15.14 (measured on 21 December 2026). The largest, 156 to 303 KB each, were records and not settings: past chats, pictures, seen lists. A change to a seen list alone now goes to a file beside the record (`lib/standalone/bookkeeping.dart`). On Android all choices are one preferences file, rewritten at each batch; it was 21 KB on a new account (`docs/reports/performance-audit.md:281-283`).

**The list of texts.** Lots are read on one thread, `lists` (`K/MainActivity.kt:132`). Its comment says a phone with 3,000 conversations once held a chat back for five seconds. Most of that is probably Android's provider, which stays, and Rust would not shorten it.

**History from another device.** `keepHistory` (`chats.dart:808`) decodes every page from the first one touched to the newest, on the UI isolate, in lots of at most 300 rows. Not timed.

### Where speed is not a reason

- Reading a page of history: 113 µs in Dart, 66 µs in Rust, in a test runner. Already in the core.
- Hushing, codes, names and picture-message bytes: small, and run rarely.
- A space's history: ten messages heard in the open space wrote 3,920 bytes and no whole record.
- Settings. `docs/reports/refactoring-assessment.md:217` advised keeping preferences in Dart. On speed alone that stands; the case is a second face and one copy.
- The restore figures of 65.7 and 41.3 ms for 100,000 rows compare two versions of the Rust, not Dart with Rust.

## What moves into the core

The door already takes calls from Dart and from Kotlin with no Flutter running (`K/Core.kt`). Three things are missing and come before unit 3: **events**, so the core can say something unasked; **host services**, so the core can ask for a secret or a provider row; and **one kept store** per process. Kotlin records are packed by hand today; the generator should write Kotlin too.

### 1. Text rules

Whether two numbers are the same, the code in a text, business names, picture-message bytes, why a picture message failed, which provider row a Google Messages row is a copy of, and formatting marks taken off. From `K/Pdu.kt`, `MmsWhy.kt`, `RcsBusiness.kt`, `GmGroup.kt`, `ContactKey.kt`, `MarkdownPlain.kt`, parts of `Codes.kt`, `Notifier.kt:338-353`, `Store.kt:1604-1720`, `GmBridge.kt:50-56` and `175-235`, and `lib/gm/google_signin.dart`. The hush rules (`K/NotifyHush.kt`) follow with the plugins chapter's classifiers.

- **Calls (`now`):** `same_number`, `number_key`, `sign_in_code`, `business_key`, `pdu_read`, `pdu_send`, `mms_reason`, `android_copy_of`, `plain_words`.
- **Host:** nothing.
- **Stays exact:** matching within 3 minutes for words and 15 for pictures; codes as in `test/code_vectors.json`; picture-message dates in seconds, texts in milliseconds.
- **Care:** the code patterns look behind themselves, which Rust's `regex` crate cannot do, and the core has no pattern crate. Write them by hand. `PhoneNumberUtils.compare` is Android's and has to be proven equal before it goes.

### 2. Private files

Making folders and files that other accounts on the computer cannot open, checking them, and putting a new file in an old one's place. From `lib/desktop/private_file_writer.dart` (957) and `profile.dart` (250).

- **Calls (`aside`):** `write_private`, `make_private_folder`, `is_private`, `profile_paths`.
- **Host:** the folder paths. Secrets stay with the system, so `VaultFiles` in `private_files.dart` stays.
- **Stays exact:** each promise the file makes on each system, and the names of the files.
- **Care:** Windows needs a real machine. The file says it is shared with Uplink Admin and Uplink Relay, so they have to load the core or keep the Dart.

### 3. Conversation rules

What happens to a conversation when something arrives, is sent, fails, is read, or comes from another device. From `chats.dart` (1,652), `chat_row.dart` (83) and `chat_marks.dart` (94), written over a small storage trait, so that it is tested with no disk and used by phone, computer and browser.

- **Commands:** `text_in`, `text_out`, `text_state`, `drop_row`, `call_note`, `keep_history`, `read_up_to`, `flag`, `draft`, `open_thread`, `join_relabelled`.
- **Queries:** `threads`, `messages`, `history`, `read_marks`, `notice_rows`.
- **Events:** `thread_changed`, `list_changed`.
- **Host:** a clock that tests can set; the friends' list; the account's name; the word "Notes" in the person's language.

These have to stay as they are:

| Rule | Where |
| --- | --- |
| A message already here is found by its name. Where no row has that name, it is the nearest unnamed row with the same words and side, within 5 seconds, or 10 minutes for an incoming one where the later of the two times is a millisecond after another row. One that comes live with no name is always kept. One handed over with no name may also match a row that has one | `chats.dart:424`, `:514`, `:766` |
| The time a row was kept is unique and only grows, and is given again when the row first goes | `:77`, `:561` |
| Read marks only move forward. News is never placed at or before the mark. Answering reads up to the answer and clears the draft | `:532-556`, `:626` |
| "Sent" only replaces "sending", and only a sending row can be dropped | `:566` |
| A row that comes with a time goes in by it. This device's own new message and its call lines go last, whatever their times. The last row gives the list its line and date, so the order is kept, not worked out. Two things do sort by time: a handover, from the first page it touches to the newest, and two conversations joined as one | `:532-556` |
| History handed to another device leaves out call lines and messages that never went, and is given only for friends of the signed-in account, and Notes. A catch-up has no limit of 300 | `:686-737` |
| A thread's number is its base plus a hash of the address, stepped by 2. The base is 2^40 beside a phone's texts, 0 elsewhere | `:333`, `overlay.dart:45` |

### 4. Database and import

One SQLite file in place of `standalone.json` and the files beside it. From `history_codec.dart` (490), `store_files.dart` (242), `bookkeeping.dart` (114), `store.dart` (88), `restore.dart` (56) and 347 lines of `standalone.dart`.

- **Engine:** `rusqlite`, built in. It is already linked in the peer-to-peer library, which does not reach the iPhone or a browser; one library should hold one SQLite. One connection writes on its own thread, two or three read, WAL is on, and commits are grouped. What cannot be fetched again is written with `synchronous=FULL`. The file is encrypted by page with a key from the system's vault: SQLCipher first, SQLite3MultipleCiphers second.
- **Tables:** threads, rows, friends, and the large records among the choices. Rows carry an **order column** and a key of **(source, id)**. Do not make (thread, message name) unique at import, since old files can hold the same message twice.
- **Commands:** `open`, `import`, `write` (the lot, awaited), `suspend`, `close`, `wipe`. **Events:** `import_progress`, `store_failed`.
- **Host:** the folder; the key, with "not now" and "not there" told apart; a word when the app is about to be suspended. iOS ends an app that holds a database lock while suspended, so `suspend` finishes writing and lets go.
- **Stays exact:** the old files are read to the letter: `{prefs, buddies, rev, next, threads}`, where `rev` may be missing, and the short-lived split form, whose `history` is 1 and whose conversations are in `standalone.json.history` (`SplitHistory` in `lib/standalone/store.dart`). The files beside count only for the revision they name. A record that makes no sense is kept under another name and the app starts without it; in a browser the person signs in again instead. A record that cannot be read just now is left as it is, and the start fails after three tries, so that nothing is written over it. An old file may hold half an emoji, written as an escape (the app checks for it at `history_codec.dart:27`). A Rust string cannot hold one, so the importer needs a rule for it.
- **Care:** the core's own reader passes on files over 32 MiB (`native/core/src/history/restore.rs:19`), and the import cannot.

A search over all history would be new. FTS5's own word splitter does not split Chinese, Japanese or Thai, and its trigram one finds nothing under three letters, so it needs a splitter of ours.

### 5. Phone and paired chats

The same rules and store for a phone's friends and for a paired computer: 212 lines of `overlay.dart` and 81 of `own_calls.dart`, which mostly repeat `standalone.dart`. The commands are unit 3's, with a base number and a file to import. The start and save costs above end. An Android bubble has a second Flutter engine in the same process (`K/BubbleActivity.kt`), so the store is one per process, not per engine.

### 6. Choices

The files behind `AppState`: 222 lines of `lib/desktop/store.dart` and the choices inside `standalone.json`. Move the large records out first, each to the unit that owns it. Then settings become a small table.

- **Commands:** `set`, `set_many`, `flush`. **Query:** `all`. **Event:** `choice_changed`.
- **Stays in Dart:** a mirror read at once in `build()`, which is `lib/app_state.dart` as it is.
- **Care:** Kotlin opens the `ui` preferences by name in 21 places in 14 files, some with no engine running, and `Backgrounds.kt` and `AccentSync.kt` write it too. That file needs a two-way copy until its readers have moved.

### 7. Android's own marks

Pins, mutes, archive, names, hidden messages, receipts, drafts and edited words of the phone's texts: `K/Store.kt:1240-1365`, `1420-1515` and `1544-1593`, `LocalTexts.kt` (183), `Friends.kt:36-60`. Commands `mark`, `hide`, `rename`, `edit_begin`, `edit_end`, `draft`; query `marks(thread)`. The host seals and opens bytes with its Keystore key and changes provider rows. An edit has two steps, with the first words kept until the row has changed.

### 8. Google Messages connector

Reading, joining and keeping Google Messages' conversations is written twice, for the phone (`K/GmWeb.kt` 487, `GmReading.kt` 111, 394 lines of `GmBridge.kt`, `Store.kt:1185-1238`) and for a computer (`lib/desktop/gm_web.dart` 638).

- **Commands:** `start`, `helper_line`, `refresh`, `send`, `react`, `delete`, `read`. **Queries:** `conversations`, `messages`. **Events:** `changed`, `ask_helper`, `notice`.
- **Host:** starts the Go helper and carries its JSON lines. The helper is AGPL and stays a program of its own.
- **Stays exact:** `gm_bridge.db` version 4 and its two unique rules; a whole reading is history unless newer than the last one less five minutes; one reading at a time.
- **Care:** the two numberings overlap. The phone's go down to -2^31 (`GmBridge.kt:508`) and a computer takes everything at or below -2,000,000,000 as its own (`gm_web.dart:26`). The core should give out numbers and map old ones once.

### 9. Picture-message state

Which picture message is waiting, why it failed, when to try again: `K/MmsDiag.kt` (127) and `K/Messaging.kt:554-744`. Calls `mms_failed`, `mms_next_try`, `mms_waiting`, `mms_kept`. The retries at 20 and 90 seconds and the 14 days an unreadable one is kept stay. The host sets alarms and writes the provider. Try it on a real carrier.

### 10. Typed calls

`lib/sms.dart` holds 901 lines of hand-written classes (18 to 861 and 892 to 948) and 190 lines with `invokeMethod` in them, 188 of which name a method by a string. The generator writes these once the calls exist. `SmsCalls` has to stay a long time as a thin adapter: 56 test files implement it.

### 11. Friends without Flutter

The core takes what the relay holds, opens it, keeps it and hands Android the notice, with no Flutter engine: `K/HubPeek.kt` (301), `Screenless.kt` (67), `MainActivity.kt:58-82`, `Notifier.kt:731-757`, `chat_notice.dart` (126). Commands `wake(budget)`, `chat_reply`, `chat_read`, `chat_mute`; event `notice` with name, picture, call sign, lines and times. It needs the routes, message keys, friends and store in the core. Notices are still gathered for 300 ms, 1.2 seconds at most, and a reply is offered 30 times, a second apart. The gain is likely memory, battery and fewer steps that can fail; nobody has measured it.

### 12. Group and friend records

Groups held over texts, their stand-in addresses, the kept friends' list, and what the phone does when a data text says a friend has something waiting: `K/Groups.kt:39-284`, `Buddies.kt`, `Friends.kt:118-146`. Commands `group_save`, `group_in`, `group_out`; queries `groups`, `people`. The address forms `@group.ghost-sms.com` and `@member.ghost-sms.com` cannot change. It needs the crypto chapter's identity key and text encryption records.

### 13. List and chat pages

Joining provider rows, marks, bridged chats and drafts into one page: `K/Store.kt:229-449` and `637-747`. Last, because it needs the units before it and the provider is probably the slow part. Queries `list_page` and `messages_page`. Provider rows cross once, in one buffer. A lot is cut by date, and no row may be on two lots.

A phone's link to a computer (`DeskSession.kt`, `Desk.kt`, `lib/desktop/remote.dart`, `cache.dart`) and Android's updater are in the desktop chapter.

## What stays in Flutter or with the system

| What | Why |
| --- | --- |
| `welcome.dart`, `unreadable.dart`, `wake.dart` | Screens, and the iPhone's wake-up |
| The provider, `SmsManager`, receivers, contacts | Android gives texts only to its own classes |
| Building and posting notifications, bubbles, the notification listener | Android's classes. The words and the decision come from the core |
| Services, jobs, alarms, local network discovery | The system decides who may run |
| Keystore, Keychain, Windows and Linux vaults | The key stays with the system; the core asks |
| Widgets, `WidgetArt.kt`, call screens, recording, voice and music output | Drawing and sound devices |
| Translation, captions, on-device summaries | Google's and Apple's own libraries |
| `PackageInstaller`, content providers | Only an Android app can be asked |
| `google_signin_flow.dart` | A screen |

About 95 of the 186 methods behind `ghost_messaging/sms` are of this kind.

## Said more than once

| What | Copies | Where they differ, and which is right |
| --- | --- | --- |
| The last ten digits of a number | 16 places in Dart and Kotlin | Short numbers and `@names` differ; `ContactKey.kt` uses seven. Decide one rule in unit 1 |
| Google Messages' client | `GmWeb.kt` with `GmBridge.kt`, and `gm_web.dart`: 200 to 250 lines alike in each | The Kotlin is the more complete: it keeps rows and allows one reading at a time |
| Packing history pages | `history_codec.dart:145-205`, `native/core/src/history/restore.rs` | Same format, held together by tests. The Rust stays |
| The shape of a row | `chat_row.dart`, `restore.rs`, `history/mod.rs` | One Rust type |
| A friend's message and read marks arriving | `standalone.dart:583-627`, `overlay.dart:186-233` | Alike but for who says the notice |
| The sign-in code finder | `Notifier.kt:338-353`, `lib/plugins/codes.dart` | The same rules, held to `test/code_vectors.json` |
| Base32 | `RcsBusiness.kt`, `Store.kt:450`, `gm_web.dart`, `lib/app_lock/totp.dart` | The two Kotlin ones can be one today |
| The Keystore wrapper | `E2e.kt`, `Desk.kt`, `AccountVault.kt`, about 45 lines | Four key names that must not change: one in each file, and the one `LocalTexts.kt:27` asks `AccountVault` for. `AccountVault.wrapKey` already takes a name and can be the one Kotlin helper |
| Write a new file, then rename | About 75 lines in all | Two different jobs. The private writer keeps its steps (unit 2); the plain one can be one helper |

`Groups.kt` and `lib/friends/groups.dart` look like twins and are not: one keeps, the other decides.

## Can go today

Each was looked for by name in the app, tests and native sides.

- `marking` in `lib/desktop/private_files.dart:21-22` and `addressOf` in `lib/standalone/standalone.dart:98-99`: nobody calls them.
- The `computers` case in `standalone.dart:712` and its entry in `lib/desktop/desk_texts.dart:44`: Dart sends `deskList`.
- The emoji call: `lib/desktop/remote.dart:752-754`, `MacPlatform.emoji`, both `DeskChannels.swift`, and its one test.
- `groupOf` and `groupForget` in `lib/sms.dart:1293` and `:1303`, with `MainActivity.kt:514` and `:518` and `Groups.forget`.
- `videoPlay`: `MainActivity.kt:430-433`, `VideoActivity` in `Video.kt:111-168`, its entry in the manifest, and `ios/Runner/DeskChannels.swift:139-141`.
- In Kotlin: `Store.kt` `clearContactCache` (112), the sender counters (944-948), `unreadCount` (1404-1416) and `Cursor.str` (1723); `GmBridge.kt` `actionsFor` (159) and `webConversations` (851); `Friends.isNet` (44); `Pdu.SEND_CONF` (20).
- Version checks that `minSdk = 29` makes always true: four in `Updater.kt`, five in `CallService.kt`, one each in `IncomingCall.kt` and `Codes.kt`.

Quicker without Rust:

- An index on `msg(conv, out, read)` in `gm_bridge.db`.
- Hand `withBridge` the drafts already read.
- Write `username_chats.json` and `own/chats.json` the way `standalone.json` is, by a worker.
- Each reading of Google Messages writes every conversation again, changed or not (`GmBridge.kt:730`). Skip the unchanged ones, after checking who reads their `updated` time (`:933`).
- One refresh at a time in `gm_web.dart:292`, and `GmListener`'s work off the main thread.
- Keep a draft beside the record, as marks are.

## In a browser

`StandaloneCalls` runs in the page over `lib/web/store.dart`, which keeps each record in IndexedDB, sealed with a key the browser made. No files stand beside the record, so each choice and message writes all of it. One tab at a time is let in, by a Web Lock (`lib/web/browser_web.dart:124`). Texts, widgets, the helper and the link do not exist there.

Two ways lead on. One is the same SQLite in the core's worker, over the browser's private file system with the `sahpool` driver: no new headers, and one connection, which the single tab already gives. It has not been tried here, and Safari's private windows lack that file system. The other is the same rules over sealed IndexedDB records, one for each page of rows. Dart that the browser shares cannot go until one of these is in.

## How it would be tested

- `test/standalone/` has ten files and 156 lines that open a test. Five of the files (`standalone`, `overlay`, `read_marks`, `chat_rows_sync`, `peers`) drive behaviour and can hold a Rust version as they are. The other five look at layout and counts: keep their data as import fixtures.
- Kotlin has 44 test files, 4,784 lines, all plain JVM. Those for unit 1's files and `GmReading` can be ported nearly line for line.
- Shared vectors exist for codes, hushing, the link and the seals. **None exists for the conversation rules.** Write `test/chat_vectors.json` first, from the Dart as it is, with a list of commands and the state after each.
- For the import: files from older versions, one cut in half, a full disk, a kill at each step, a record over 32 MiB, half emoji, doubled messages.
- Nothing covers receivers, the notification listener, provider queries, `gm_bridge.db` upgrades or a start with no screen.

Measure first: the start on a mid-range phone with 5,000 and 50,000 messages; one message beside records of 2, 10 and 30 MB, on a phone and in Chrome and Safari; a page of the list split into provider and joining; a cold start with no screen; SQLite inserts on a phone; a 200 KB buffer across JNI.

## Not looked at

- Any timing on a phone or in a browser.
- `private_file_writer.dart` was read in part, as were `Desk.kt` and `Notifier.kt` by the second reader.
- `CallService.kt`, `Scribe.kt`, `LiveCaptions.kt`, `Translate.kt`, `Summaries.kt`, `WidgetArt.kt` and `MusicSink.kt` were only searched.
- Whether `MarkdownPlain.kt` and `lib/chat/message_format.dart` agree.
- How phone makers' message providers differ.
- The 619 reads and 520 writes of choices: counted by a script, not read.
- `rusqlite` on `sahpool`, and any page encryption in a browser, are known from their documents only.
