# The systems it runs on, building and testing

This part sits between the app and each system: the runners for Mac, iPhone, Windows and Linux, the desktop app's own services (updates, the link to a phone, the secret store), the browser's half, the hook that builds the core, and the tests. It is 34,958 lines of hand-written product code: 16,000 of Swift and C++ in the four runners, 13,797 of Dart in `lib/desktop`, 1,722 in `lib/web`, 391 in four browser halves elsewhere, 67 in the hook, and 2,981 of Kotlin for the phone's side of the link and Android's updater. Beside them stand 4,241 lines of Rust in `native/core` and 360,057 lines of tests. The units replace about 7,360 lines (5,675 of Dart, 1,397 of Kotlin and 290 of Swift), and by our judgement about 5,880 of those would go. The most useful thing to know is that **the runners should mostly stay, and that the large units of every chapter wait for units 1 to 3 here**: the core cannot yet speak first, ask the host for anything, or be tested against a clock it is given.

"K/" below stands for `android/app/src/main/kotlin/com/infamousvague/ghostmessaging/`. The core's Dart side moved to `native/core/dart` as this was written (commit dd54d3575); where another chapter says `lib/core`, look there.

| # | Unit | Lines it replaces | Lines gone | Size | Why |
| ---: | --- | ---: | ---: | :---: | --- |
| 1 | Events and host questions | 0 | 0 | L | Another UI needs it |
| 2 | One folder of examples | 0 | 0 | M | One copy |
| 3 | A build for one library | 0 | 0 | M | Speed (of building) |
| 4 | App updates | 1,668 | 1,350 | L | One copy |
| 5 | Update installers | 608 | 450 | M | Another UI needs it |
| 6 | Secret store | 324 | 280 | S | Another UI needs it |
| 7 | Phone link session | 1,935 | 1,650 | L | One copy |
| 8 | The phone's texts | 2,171 | 1,650 | XL | Speed and one copy |
| 9 | End of old linking | 401 | 350 | M | One copy |
| 10 | The browser's host | 255 | 150 | L | Another UI needs it |

"Lines it replaces" is counted with `wc` or by range. "Lines gone" is a judgement.

Counted in other chapters and left out above: the link's sealing (`lib/desktop/link/crypto.dart`, `K/DeskCrypto.kt`; keys, unit 7), private files and folder names (`private_file_writer.dart`, `profile.dart`; store, unit 2), Google Messages (`gm_web.dart`; store, unit 8), and the peer-to-peer library with the VPN (network, unit 2).

**Already done:** cutting and rebuilding updates is Rust in `native/core/src/update`, a browser has the core as WebAssembly, and CI has a job for it.

## What costs time today

Flutter's UI isolate runs on the platform's main thread, so anything slow on either holds the window.

| Path | Where, how often | Cost, and how it is known | Cure |
| --- | --- | --- | --- |
| Pasting a picture with no usable PNG on a Mac (`macos/Runner/DeskChannels.swift:169-191`) | Main thread, inside the key monitor (`MainFlutterWindow.swift:153`), each such paste | "About half a second, in which nothing on the screen moves", for a screenshot of a whole screen, by the code's own comment | Swift: swallow the key, convert on a queue, send the path after. Likewise a BMP on Windows (`windows/runner/clipboard.cpp:97-127`, not timed) |
| The splash waits for the update look (`lib/desktop/main.dart:299-302`) | Every launch | Up to 8 s where the feed is slow (`lib/desktop/ui/launch_splash.dart:320`). Waiting, not work | Look while the app loads. What has started must then be able to stop |
| A paired computer reads the phone's whole list again (`lib/desktop/remote.dart:347-386`) | UI isolate for the decoding; each change the phone reports without naming a conversation (thread -1), and each time the link comes back | The list in lots of 250, sorted, then up to eight conversations. Not timed; grows with the list | "What changed since N", in any language |
| A picture coming over the link (`lib/desktop/link/session.dart:236-283`, `remote.dart:1146`) | UI isolate, each piece of 384 KiB | About 5 ms a piece to open, so about 40 ms for a 3 MB picture. Worked out from 642 µs for 64 KiB (compiled Dart, quiet M5). JSON and base64 come on top, not timed | The core: 11 µs for the same 64 KiB |
| Starting a recording on Windows (`windows/runner/call_video.cpp:428-448`) | Platform thread, each recording | Joins the last recording's thread, then waits for the encoder to answer. Not timed | C++: answer the channel later |
| Leaving other apps' sound alone on Windows (`windows/runner/ducking.cpp:54-82`, called at `:196` and `:210`) | Platform thread, at start and before each call | Walks every sound device and session. Not timed. The watcher thread makes the same walk at once (`:183`) | Drop the call at `:196`; do the other on the watcher |
| Secrets on Windows (`lib/desktop/system_vault_io.dart:62`, `:71`, `:80`) | UI isolate, each read and write | A system call and a file. Not timed. Linux does the same work aside | `runAside`, or unit 6 |

The VPN's and Tor's waits are in the network chapter, and what a browser pays is further down.

**Speed is not a reason to move most of this.** Rebuilding an update was the one heavy job, and it has moved: 7,490 ms in Dart against 212 ms in Rust on Linux (`docs/development/incremental-updates.md:87-88`). What is left of updating waits for a network. The runners' slow spots are system calls made on the wrong thread, and Rust alone would not change the thread. The way across is no reason to hold back: an empty call from Dart into a small Rust test library costs 0.01 µs, and one that brings back 1,000 bytes 0.09 µs (quiet M5). The core's own door, which also makes and wipes room for each request and answer, was not what was timed.

Building and testing cost only the people who work on the app. In CI run 51869106183 the longest app-test job took 1,483 s. The tests hold 798 fixed sleeps, about 109 s as written.

## What moves into the core

### 1. Events and host questions

The core answers calls (`native/core/src/door.rs`) and cannot say anything unasked. This is the event channel the screens chapter wants, plus the side that faces the system.

- **Events:** `next_events` on the port that `aside` answers already use (`native/core/dart/lib/src/door_io.dart:81`), a callback in Kotlin, and `postMessage` from the browser's worker (`native/core/web/uplink_core.js`).
- **Host questions:** an event `Need{ticket, what}` and a command `have(ticket, answer)`, for a secret, random bytes, a WebCrypto signature or a system prompt.
- **Time:** `wake_at(ms)` as an event, and `now` given with each command. The core starts no timers a test cannot move.
- **Sockets and disk:** the core's own on five systems, the worker's in a browser.

Two rules come from the code as it is:

1. **A handle, not one global core.** An Android bubble is a second Flutter engine in the same process (`K/BubbleActivity.kt:16`, `lib/main.dart:360`), and many tests build two or more installs in one process.
2. **Work done in place cannot wait for the host.** Tests answer `aside` calls in place (`debugCoreInline`, `test/flutter_test_config.dart`). A call waiting there for a Dart `Future` would wait for ever. So a question is always an event, answered by a later command.

And one for words: **the core answers codes and values, never English.** Phrases for 27 languages are gathered from Dart literals (`tool/l10n.dart`, `test/l10n_test.dart:49`). One written in Rust would drop out of all of them, and nothing would fail.

Build the first test host with it. `FakeClock` (`test/support/fake_p2p.dart:34-88`) has the shape: a clock moved by hand, timers in order, and a way to run until all is quiet.

### 2. One folder of examples

Shared examples (vectors) hold two copies of a rule together while one is on its way out. There are 13 files in three places: `test/vectors` (6), `test/*_vectors.json` (6) and `native/core/fixtures/search_v1.json`. Put them in one folder that Dart, Rust, Kotlin and the relay all read, one file a format, with the version in its name.

Other chapters ask for examples that do not exist: envelopes, the hub's messages, circle manifests and keys, Files entries, call packets, the shared record, notes, forward secrecy. Write them **from today's Dart, before it is touched**. The relay keeps Dart copies of the automod and the team protocol, held equal to the app's by tests (`test/automod/automod_test.dart:253`, `test/market/market_team_test.dart:25`). Once the app's Dart goes, only the examples hold them.

### 3. A build for one library

The network chapter folds `native/p2p` into the core. The build is not ready: `native/core/dart/hook/build.dart` builds the crate from nothing in each of Flutter's output folders. That is bearable with the 100 packages in the core's lock file. With the peer-to-peer library the two lock files together name 725 (692 in the library's own), in roughly ten CI jobs. A lock file covers every system, so one build compiles fewer; how many was not counted. So first, in this order:

1. One cargo folder for all of the hook's builds on a machine, and a cache for it in every CI job that runs Flutter. No job has one today: the core's own job keeps `native/core/target` (`.github/workflows/pr-ci.yml:354-356`), and the hook builds in Flutter's output folder instead.
2. The C compiler and archiver for Android. The hook sets only the linker, and the peer-to-peer library compiles C.
3. Every crate the core is made of watched, not `native/core/src` alone.
4. One script that checks a built library: its functions, Android's 16 KB pages and soname, one copy only. Half is in `tool/build/build-p2p.sh`, the rest spread over the release scripts.
5. Rust coverage beside Dart's. `tool/ci/coverage.dart` counts Dart only and fails when the total falls by a point (`:27`), and each unit that moves takes well-tested lines out of the sum.
6. In a browser, a hash in the names of `uplink_core.wasm` and `uplink_core.js`, and a size limit that fails the build. Only files named so are kept without asking again (`services/relay/lib/web_app.dart:128`, `:194`), as the app's script is.

Cargo ignores a path dependency's own profile and lock file, so its pins must be written again in the core. Panics must still unwind, or one fault ends the app. And the SDK also names a library `uplink_core`, so the two cannot be linked together as they are. DeepFilterNet stays apart: C calls it on the call's sound thread.

### 4. App updates

Reading the feed, deciding, fetching by pieces, checking. From `lib/desktop/updates.dart` (503 lines by range), `update_chunks.dart` (432), `update_download.dart` (151), `update_keys.dart` (13), `K/UpdateChunks.kt` (319) and about 250 lines of `K/Updater.kt`.

- **Commands:** `updates_start(feed, part, installed, folder)`, `check`, `fetch`, `restart`, `set_auto`. **Mirror:** `{phase, version, progress, problem code}`.
- **Host:** what is installed, the folder, Android's permission to install. Whether the connection is metered could be asked too, but nothing asks it today. The installing itself is unit 5, or Android's package installer.
- **Needs:** unit 1, HTTP in the core, and P-256 checking (keys, unit 1).

The two state machines are **not** the same rules, so the differences become settings: a computer looks as it opens and every hour, Android as it opens (twice a day at most), as it comes to the front (once a minute at most) and every ten minutes while it stays there (`K/Updater.kt:156-196`, `K/MainActivity.kt:841-846`), and both as a page opens (every five minutes at most); Android also restores a waiting update from disk, asks for permission and has an automatic setting.

**Stays exactly:** the signed text `uplink-update v1`, then what, version, build, SHA-256 and size, one to a line (`updates.dart:151`); the feed's keys and its 64 KiB limit; packages from 1 to 500 MiB; the `UCMAP01` piece map (64-byte head, 36 bytes an entry, big-endian). A strict 206 answer with the right `Content-Range`; `If-Range` only with a strong tag; pieces used only where they save 5% or more; gaps under 32 KiB joined; ranges of 4 MiB; one retry, then a plain download. The whole package is hashed at the end whatever way it came, and the last one kept until the installer takes the new one. No existing file is written over. The feed is still read while an update waits.

### 5. Update installers

How each computer puts an update in place: `WindowsUpdateHost` (69 lines) and `LinuxUpdateHost` with its kinds (249) in `updates.dart:669-1004`, and about 290 of the 400 lines in `macos/Runner/UpdatesChannel.swift`. Any other desktop face would need the same.

- **Calls (`aside`):** `installed()`, `stage(path, sha, bytes)` answering ready, manual or a refusal code, `swap_and_open()`, `settle()` at launch.
- **Host:** ends the app when told. The Mac's check of the developer's signature uses Apple's Security framework, which Rust can call, or it stays in Swift as one host question.

**Stays exactly:** the Mac's files (`pending.json`, `launched-<build>`, `install.log`, the hidden `.<name>.app-update` beside the app), since the copy that installs and the copy that opens are different versions. The same goes on Linux for the folders `.ghost-messaging-update` and `<folder>.old` (which the new version removes as it starts) and `GHOST_DESK_AGAIN`, and on Windows for the installer's switches, `/RELAUNCH` among them (`lib/desktop/updates.dart:690`, `:857`). A staged update is swapped in at quit too (`UpdatesChannel.swift:331-335`). After "Restart to update", the old app comes back if the new one gives no sign for two minutes. Where one-step swapping is impossible, two steps with a way back (`:281-295`). The bundle's name, team and a greater build number are checked before anything moves. Every refusal removes the hidden folder.

**Care:** a fault here cannot be mended by the next update. Move one system at a time, each tried on a real machine from the last release and to the next.

### 6. Secret store

The keys chapter leaves the secret store with each system and has the core ask by name. That is right for Apple and Android. On Windows and Linux the answerer is Dart calling C libraries (`lib/desktop/system_vault_io.dart`, 324 lines), so there the core can answer itself, off the UI isolate.

- **Calls (`aside`):** `secret_get`, `secret_put`, `secret_delete`. Each answers **found**, **missing** or **refused**.

**Stays exactly:** refused is never taken for missing (`lib/desktop/platform.dart:25-27`). On Windows and Linux the marker `uplink-vault-v1`, left in the folder's file where the vault holds the secret, tells the two apart (`lib/desktop/private_files.dart:11-19`), so it stays too. A secret is read back before the older file is retired (`private_files.dart:30-53`). Windows' files are `%LOCALAPPDATA%\Uplink\vault\<name in hex>.dpapi` with their fixed extra bytes; Linux's items have the schema `im.satellite.uplink.Secret` with the attribute `account`. A ready-made keyring crate would look elsewhere and find nothing, so call the same C functions. A locked keyring on Linux may ask the person, with two minutes allowed.

### 7. Phone link session

Finding the phone, proving who is who, keeping the connection, changing keys, pairing. Dart holds the computer's end (`lib/desktop/link/link.dart` 789, `session.dart` 326, `relay_socket.dart` 245) and Kotlin the phone's (`K/DeskSession.kt:18-233`, `K/Desk.kt:168-392`, `K/DeskService.kt:270-403`: 575 lines). One machine with a role replaces both.

- **Commands:** `link_open(role, pairing)`, `pair_begin`, `pair_confirm`, `pair_cancel`, `set_mode`, `unpair`, `request(method, args)`. **Events:** `state`, `asked`, `phone_event`, `rekeyed`. **Mirror:** via, phase, refused, last problem.
- **Host:** addresses found by Bonjour or Android's NSD, "the network changed", and Android's foreground service.
- **Needs:** units 1 and 6, sealing (keys, unit 7), sockets.

It is not desktop only: an iPhone with a kept pairing runs it too (`lib/main.dart:238`).

**Stays exactly:** `v` is 1 in the hello, with everything newer said beside it. Two kinds of frame, at most 1 MiB, with four length bytes on a local connection. The next key is on disk before `rekeyed` is sent. "Unknown" is believed only when it comes through the relay (`link.dart:467`). With the relay ready, all local tries together get 1.5 s. The computer pings every 20 s, since the phone drops a silent local connection after 90. Id, channel and cache key come from the pairing's key, never from the changing one.

### 8. The phone's texts

What a computer holds of the phone's conversations: the list, the messages, pictures in pieces, and which side answers each call. From `lib/desktop/remote.dart` (1,372, less 129 lines of host work), `cache.dart` (496), `desk_texts.dart` (179) and the phone's half of the asking, `DeskCalls` in `K/DeskSession.kt:379-631` (253).

Change the question before changing the language. Today the phone names the conversation that changed, and the computer reads that one again. But for much else (a contact, a name, a flag, a delivery report, an edited or deleted message) it says only that something changed (thread -1), and then, as when the link comes back, the computer reads the whole list (`lib/desktop/remote.dart:460-478`). **The phone should number its changes and answer "since N"**, and the rows should go into the core's database (store, unit 4) instead of `cache.dart`'s files. An older phone still gets the old way.

- **Commands:** the store chapter's unit 3, sent across the link. **Query:** `part(id)`, giving a path. **Events:** `changed(threads)`, `text_arrived`.
- **Host:** opening files, recording and playing (`remote.dart:738-791`, `:854-889`, `:916-962` stay in Dart). On the phone, Android's provider rows stay in Kotlin.
- **Needs:** 7, the database, conversation rules.

**Stays exactly:** 250 conversations a lot, 384 KiB a piece, 12 MiB a file, 8 uploads at once and 36 MiB in all, five pictures a message, five minutes for an unsent upload (`DeskSession.kt:603-622`). At most two picture pieces are asked for at once, over all pictures. A send carries a name, and the phone remembers 500, so asking again does not send twice. Only a whole list is written to disk. Thread -1 means the whole list, and numbers at or below -2,000,000,000 are Google Messages; make the thread a typed id. Older computers' requests are still answered.

### 9. End of old linking

A computer can have a phone in two ways. In the newer it has its own identity and only borrows texts (`DeskTexts`). In the older it takes on the phone's identity, and the two lists of friends are merged each time they meet (`own_calls.dart`, 295 lines, 81 of them counted in the store chapter, and `lib/desktop/main.dart:483-669`). A paired computer with no username of its own still takes the older way (`main.dart:247-264`).

Porting both would carry about 400 lines of rules into the core for old pairings. A migration is better, if the owner agrees: such a computer signs in to the phone's account, and the old path is deleted some releases later. Until then: a removed or blocked friend stays so, the later mark wins (`own_calls.dart:170-200`), and a field emptied on the computer is not filled again with the same value (`main.dart:645-669`).

### 10. The browser's host

The store and network chapters put a browser's record and connection in the core's worker. This unit is what the worker needs for that: IndexedDB, a WebSocket, `fetch` and WebCrypto, answered to the core as host questions. From `lib/web/store.dart` (105), `lib/web/http_web.dart` (37), `lib/net/hub_link_web.dart` (81) and `lib/voice/space_history_web.dart` (32).

**Stays exactly:** database `ghost-messaging` version 1, store `kept`, whose sealing key cannot be exported and so is used only through asynchronous WebCrypto. The tab's lock is taken before the store opens. A wipe closes its own connection first and answers `versionchange` by closing (`lib/web/browser_web.dart:239-242`), and a worker that holds the store must do that too. Nothing is written after a close.

## What stays in Flutter or with the system

| Stays | Why |
| --- | --- |
| Windows, title bars, drag and drop, menus, single instance, quitting (all four runners) | System APIs tied to the window |
| Call sound, call recording, ringing, ducking, music feeds, voice changing | They run on WebRTC's own threads, with buffer lengths that differ by system on purpose |
| Keychain and Keystore, security-key prompts, Touch ID, Bonjour, notifications, pickers | The system's own. The rules around them can move with the feature |
| Apple's model, captions and translation; Android's services and receivers | The system starts them or owns them |
| `lib/desktop/ui` (about 2,100 lines), `lib/web/app.dart`, `browser_web.dart` | Drawing, the order things start in, and what only a page may do |

## Said more than once

| What | Copies | Do they differ, and which is right |
| --- | --- | --- |
| Seven Swift files, `macos` and `ios`: `CallRecorder`, `LiveCaptions`, `LocalAi`, `MusicSink`, `Scribe`, `VpnChannel`, `PacketTunnelProvider` | 2 each, 1,832 lines a side | No (`cmp`). `Sounds.swift` shows the way: the iPhone's project points at the Mac's file (`ios/Runner.xcodeproj/project.pbxproj:85`) |
| Bonjour, security-key and frame code in the two `DeskChannels.swift` | 2, about 255 lines | No, by the second reader's `diff` |
| Fetching by ranges | Two in Dart, one in Kotlin | Dart fetches four at a time, Kotlin one. Dart's is right |
| Silence in a call recording | Swift and Kotlin, C++ | Swift and Kotlin lengthen the file. Windows writes the zeros (`windows/runner/call_recorder.cpp:122-133`). The first is right |
| Google Messages' own lines about a conversation (status "tombstone"), left out | `gm_web.dart:506`, `K/GmWeb.kt:253` | Kotlin ignores case, Dart does not. Kotlin's covers both |
| Test stand-ins | `VoiceRoute` (1,594 repeated lines), `VoiceMedia` (322), `BuddiesPort` (298), `settle` and `until` (about 220) | Exact copies. One each in `test/support` |

## Can go today

None of this needs Rust. Callers were searched for in the code.

| What | Lines | Why it is safe |
| --- | ---: | --- |
| One copy of the seven Swift files | 1,832 | Equal byte for byte. The calls (1,041) and features (309) chapters name five of them; count once. Without the Mac's system VPN, two go altogether |
| One copy of the shared parts of `DeskChannels.swift` | about 255 | As above |
| The iPhone's part of `tool/build/build-p2p.sh` | 20 | No app links what it builds. Unit 2 of the network chapter builds it another way |
| `LinkOffer`, `lib/desktop/ui/link_offer.dart:68-114` | 47 | Only a test builds it |
| `videoPlay` on an iPhone: `ios/Runner/DeskChannels.swift:139`, `play` and its helpers in `DeskVideo.swift:89-129` | about 40 | No Dart caller. Keep `topController`. The Android half is in the store chapter |
| `RunnerTests` in both Apple projects | 28 | Empty. The target must leave the Podfile, scheme and project together |
| `RelaySocket.forget()` and `refused` (`relay_socket.dart:52`, `:136`, `:175`) | 9 | Nobody calls or reads them |
| The `ownTopBar` branches, `macos/Runner/MainFlutterWindow.swift:10`, `:44-54`, `:70`, `:365` | about 9 | A constant, always true |
| `queued` on the voice channel, three systems | about 8 | No Dart caller |
| `rangesFetched`, `update_chunks.dart` and `K/UpdateChunks.kt` | about 9 | Set and never read by the app |
| The ducking walk at start, `windows/runner/ducking.cpp:196` | 1 | The watcher thread does the same at once |

`review_sync.dart` (200 lines) is a developer's tool inside every shipped build, and could have an entry point of its own.

## In a browser

The core is there: one copy in the page for `now` calls, one in a worker for the rest, answered in turn (`native/core/dart/lib/src/door_web.dart`). It is 1,585,446 bytes, 420,936 with Brotli, asked for with the first files (`tool/lib/web_early.mjs`). The app's own script is 14,790,621 bytes and 3,711,373 as sent (PR 2042), so each unit that leaves Dart should make a visit smaller. Nobody has measured that.

What a browser pays today:

- Starting: 736 ms from the script to `main()` on a Mac, 3,091 ms with the processor slowed four times (PR 2042).
- Signing in Dart on the page: 56.6 ms each, against 0.3 ms by the browser (PR 2042). Mend it at `netSign` (`lib/standalone/standalone.dart:530`). `docs/security/forward-secrecy.md:506` says the browser signs already, which is out of date.
- Every save writes the whole record, and joins the whole history again once it passes 256 K characters (`standalone.dart:222`, `:275`). So a browser keeps 300 messages of a space where other devices keep 5,000 (`lib/voice/hangout.dart:195-196`). A record for each room lifts that without Rust.
- Two fonts few choices use, Arimo and Atkinson Hyperlegible: 663,772 bytes before the first picture, for everyone.

Three limits for the core's browser half. A thread, a file or a clock compiles there and fails when called, so host work goes through unit 1. Whole numbers are exact only to 2^53 on the Dart side. And a fault throws away the worker's copy with all it holds, so a core that keeps things there must be able to open them again.

## How it would be tested

There are 1,141 Dart files under `test`: 985 test files run offline, with about 10,250 cases, and 96.0% of Dart lines are covered (run of 22 December 2026). By the second reader's count:

| Tests | Size | What a move does to them |
| --- | --- | --- |
| Reach an owner of state | About 573 files, 7,250 cases | Need a stand-in for the core that answers as `Sms.calls` does today |
| Touch no screen and test code that moves | Up to 98,000 lines | Look at each: many become Rust tests |
| Of those, on the in-memory relay | 72 files, 30,176 lines, 887 cases | Keep. They say what the core must do, whatever it is written in |
| Untouched | About 238 files, 1,690 cases | None |

For this chapter's units:

- **Updates:** five `test/desktop/desk_update*_test.dart` files and a fixed piece map that Rust checks. Keep a fake server that answers 200, a wrong range, or half a file.
- **The link:** `test/desktop/desk_link_test.dart` (36 tests) scripts both ends, and `test/desk_vectors.json` holds the sealing. No automatic test runs the Dart computer against the Kotlin phone; `integration_test/desk_live_test.dart` does it by hand. One machine with two roles can be tested against itself and against a recorded older phone.
- **Secrets:** `desk_vault_test.dart` reads the Swift source as text (`:143`), as do `tool/ci/mac_keychain.test.mjs` and `mac_media.test.mjs`. Add a CI test on Windows and Linux that makes, reads and removes a real secret.
- **Runners:** Windows' recorder and music feed have checks run by hand (`tool/voicebench/call_video_stub/run.sh`, `tool/spotify/feed_check.cpp`). Linux's runner has none.

31 test files read Dart source to hold a rule, such as every field taking part in a comparison (`test/ui/chat/perf_audit6_thread_test.dart:1037`). Each needs a new keeper when its Dart goes. Some saved files are compared byte for byte (`test/voice/space_history_test.dart:471`), so Rust must write JSON keys and numbers the same way.

## Not looked at

- **Nothing here was run.** Times are from earlier runs, the quiet bench or the pull requests named.
- **Not timed by anyone:** the link's JSON, the phone's list, Windows' secrets, ducking and recording waits, the hook's share of a CI job, and any core call in WebAssembly. No phone has been timed.
- Only the browser's and the Mac's sizes are known. Test counts come from patterns and may be a few off; about 30 files were opened.
- `native/p2p` was read by its interface and the opening of each file. What it adds to the core's size is unknown.
- `K/Updater.kt` was read as an outline with its download, project files only searched. No Rust crate was tried for Bonjour, the Mac's signature check or Linux's keyring.
