# Across all of it: what is measured, timers, twins, the thread that draws, the protocol, and how others have done this

This chapter is about what every other chapter leans on: the numbers there are, what wakes the app, what is written twice, what runs on the thread that draws, and the messages Uplink sends. The app and its packages are about 407,000 lines of Dart (`wc -l`, 25 December 2026, while other work was changing them). The other chapters put about 180,000 down as able to leave, added up before taking out what two of them both count, such as automod. The units here take in 1,031 lines, most of them in files that other chapters count too. The most useful thing to know is that **the big gains so far came from doing less work, not from the language**, and that the core has to own the data it works on: handing a large record from Dart to a worker can cost the drawing thread as much as the work it was meant to be spared. So the case for one core is a few real gains in speed, and a large gain in having one copy that any face can use.

## The units

| # | Unit | Dart lines | Lines gone | Why | Size | Counted in another chapter too |
| ---: | --- | ---: | ---: | --- | --- | --- |
| 1 | Events and lists | 0 | 0 | Another UI needs it | M | The door itself is platforms 1 |
| 2 | Host services | 0 | 0 | Another UI needs it | M | Platforms 1 |
| 3 | Scheduler | 271 | 271 | One copy | M | The WebSocket openers, in part |
| 4 | Signed forms | 90 | 80 | One copy | S | Yes, in five |
| 5 | Signed requests | 354 | 250 | One copy | S | Yes, in network, files and features |
| 6 | Message types | 316 | 316 | One copy | L | Yes, in network 5 |

"Dart lines" is counted; "lines gone" is a judgement. Two more foundations are planned elsewhere: one native library (network 2) and one way to ask the relay (keys 9). Below, `K/` is `android/app/src/main/kotlin/com/infamousvague/ghostmessaging/` and `R/` is `services/relay/lib/`.

## What costs time today

"Quiet M5" is an idle Apple M5, compiled code, medians, measured on 25 December 2026 with small programs that are not in the repository. "Audit notes" are the notes of the December 2026 speed audit, also not in the repository: the whole app in profile mode, with a made-up account of 200 chats. "Test build" is the test runner, which overstates Dart. One job, the recap of 5,000 lines, looked 13 times slower than Rust there, and 6 in a profile build.

| What | Thread | How often | Cost | How known |
| --- | --- | --- | --- | --- |
| 200 new messages handed over by another device, taken into a space of 5,000 | UI | Catching up from another device | 328 ms, or 9.9 where the space holds all 200 already. A lot is added in one go, so the list is copied once (`lib/voice/hangout.dart:2368`). Messages that come one at a time copy it each time (`:2225`) | Test build, noisy |
| Handing a whole record to the isolate that writes it | UI | After a change, for the kept chats of Signal, WhatsApp and Matrix (`lib/inbox/kept_writer.dart:138`). The networks that share `lib/inbox/account_helper.dart` encode theirs on the UI isolate in turns of about 32 KB (`:3574`) | 313 ms at 12 MB, where encoding it in place takes 321. Five times cheaper than encoding at 0.6 MB | Measured for the audit |
| Signing in a browser, where Dart does it | The page | Each statement or request | 190 ms in one measurement, 57 in another, against 1 ms or less by the browser itself | `docs/security/forward-secrecy.md:503-507`; the platforms chapter |
| Worst frame after start | UI, then raster | Once a start | 14 to 19 ms to build and 23 to 39 to paint in the audit's three quiet runs, 31 to 56 and 46 to 63 in three made while the Mac was busier. Flutter's own | Audit notes |
| Building and drawing the list of conversations once | UI | Each build of Messages | 55.8 ms with 2,000 chats in one set of runs, 103 in another. The sorting (`lib/ui/chat/conversations.dart:785`) is part of that and was never timed alone | Test build, noisy |
| Opening a chat of 3,000 | UI | Each opening | Worst frame 18.0, 12.5 and 19.8 ms in the audit's three quiet runs, and 47.5, 8.2 and 11.9 in three others, so not a steady number | Audit notes |
| P-256 in Dart | UI for signing, and for checking fewer than eight together (`lib/voice/seal_check_io.dart:17`). Sealing and opening a friend's message are on a worker (`packages/uplink_crypto/lib/forward_secrecy.dart:625`, `:655`), except in a browser | Each message signed, sealed or checked | 1.1 to 2.8 ms each. Seven checks in one turn are 7.5 ms | Quiet M5 |

Read in the code and never timed: every line from a network's helper program, decoded on the UI isolate (`lib/inbox/account_helper.dart:3763`, and the same in `signal.dart`, `whatsapp.dart` and `matrix.dart` beside it); the settings file, 2.4 MB in one real account at 0.15.14 and written whole when a setting changes (`lib/desktop/store.dart:178`), though from 256 KB up a worker makes the bytes (`:112`); and voice levels in a call, read every 150 ms for up to four people (`packages/uplink_voice/lib/rtc.dart:267`).

The same work in both languages, on the quiet M5:

| | Dart | Rust |
| --- | ---: | ---: |
| Sign with P-256 | 2.56 ms | 0.029 ms |
| Agree on a key | 2.79 ms | 0.10 ms, called from Dart |
| Check a signature not seen before | 1.07 ms | 0.10 ms |
| Seal 64 KB | 0.64 ms | 0.010 ms |
| SHA-256 of 64 KB | 0.25 ms | 0.019 ms |

The door is cheap. An empty call takes about 0.01 µs, an answer of 1,000 bytes 0.09 µs, and one of 1 MB 70 µs copied or 7 read in place. What costs is the shape of what crosses: 1,000 message rows become Dart objects in 1.6 ms from JSON and in 0.13 ms from packed bytes. So answers cross packed and in pages, never as JSON.

**What has been learned so far**

- *Doing less beat changing language.* In the audit notes, twelve chat switches fell from 18,402 to 8,403 million instructions and from 30.1 to 2.3 MB written. Fifteen seconds of a busy circle fell from 149 MB written to 1.5. All of that was Dart.
- *Rust gave less in the whole app than in its own tests.* Seven moves cut instructions under constant load from 120,272 to 71,633 million, but processor time only from 8,620 to 6,961 ms, or 19%. Idle scrolling, opening a chat and searching did not change. Promise processor time, not instructions.
- *Some moves were plainly worth it.* The checksum of a 64 MB file went from 278.6 to 32.9 ms on Linux (`docs/reports/refactoring-assessment.md:190-195`).
- *Leaving the thread that draws matters more than leaving Dart.* In a search over 50,010 messages, typing was held for 36.0 ms when the work was done in place, 0.17 in a Dart isolate and 0.30 in Rust. Rust then had the result on the screen in 30 ms against 45. (From `docs/development/native-search.md`, removed when search joined the core.)
- *The seam can cost more than the work.* Dart once spent 4.9 ms clearing a 4 MB buffer that Rust sealed and hashed in 1.9.

**Where speed is not a reason.** Scrolling, the first picture, animation, video, typing (0.6 to 2.0 ms to build a frame, over six runs), decoding the relay's messages (no cost ever measured), navigation, preferences and sign-in. `docs/reports/refactoring-assessment.md:217` advised keeping navigation, preferences, sign-in, chat coordination and the relay in Dart, since no gain was measured. On speed that still holds. The case for moving them is one copy and other faces.

### Timers

There are 105 repeating timers: 77 in `lib` outside the screens, 22 in `lib/ui` and 6 in the packages. Sorted by reading them, 26 are a real beat such as a ping, 21 ask again and again for something that could be told, 18 draw, 17 look whether a known time has come, 9 read a record again, 8 are for sound, and 6 are measuring aids or part of a paced timer.

A computer at rest makes about 4,190 timer turns an hour, or 1.2 a second, worked out from the intervals. The audit measured 21 to 28 wake-ups a second at rest, so timers are about 5% of them. **A scheduler makes the code smaller. It will not make an idle computer visibly quieter.** Four habits are worth ending on their own account, in Dart, today:

- `lib/net/auto_relay.dart:94` times all twenty official relays every 15 minutes, also with the app put away.
- `lib/net/circle_fallback.dart:197` may do the same every 10 seconds while the app is on a circle's relay or cut off. That is rare.
- `lib/desktop/link/link.dart:266` looks for the phone every 3 seconds, at the same pace for an address that never answers.
- A paired computer asks the phone for its spaces every 8 seconds, or every 2 minutes with its window hidden (`lib/voice/channels.dart:514`, `:491`), and for its friends every 20 seconds (`lib/friends/buddies.dart:812`), where the phone could say that something changed.

The app also polls its own Rust, for Tor's state every 500 ms while it finds its way in (`lib/net/tunnel/tunnel.dart:287`) and the VPN's every second while it is on (`lib/vpn/tunnel.dart:151`). Both are in the direct-connection library (`native/p2p/src/tor.rs`, `native/p2p/src/vpn.rs`), so unit 1 ends them only once that library has joined the core (network 2).

## What moves into the core

The core today is 4,179 lines of Rust and 28 calls (`native/core/src/calls.rs`). It answers. It cannot speak first, keep time, reach the network or ask the app for anything. Units 1 to 3 give it that, and most units in the other chapters wait for one of them. Build each as small as its first user allows.

### 1. Events and lists

The platforms chapter plans the way out of the core. This is what goes through it. An event says what changed and in which list. A burst is one message, and at most one is sent for each frame, because every message through a Dart port costs a turn of the UI isolate. For a list the core holds a window, say pages of 64 rows and at most 640, and sends the whole window with its revision. Changes to single rows come later, and only where a measurement asks for them: 100 packed rows take 13 µs to read.

Two things must be right from the first day. A full queue or a skipped revision makes the reader ask for the whole window again. And Android can have a second Dart engine, for a chat bubble (`K/BubbleActivity.kt:19`, `lib/main.dart:357`), so there is a list of listeners and never just one.

Interface: `watch(list, window)`, `move(window)`, `unwatch`; events `ListIs{list, revision, rows}` and `Changed{what}`.

### 2. Host services

What only the host has. The core asks with a numbered event, and the host answers with a call.

| Service | Why the host keeps it |
| --- | --- |
| Clock and random bytes | So that a test can give them. In a browser they are the page's |
| Files, by a folder given at the start | The place differs on each system. A browser has none |
| Named secrets, and signing with a key that cannot leave the keystore | Android's keystore, Apple's keychain, a browser's WebCrypto. The answer always comes later |
| Network changed, app seen or away, slept and woke, account changed | The system tells the host, and the host tells the core once, not each part of it |
| `wake_at(time)` | Only the system can start a closed app |

It deletes nothing, but stops each later unit from inventing its own way.

### 3. Scheduler

Keeps time for everything in the core: `every(seen, away, slack)`, `at(time)`, `soon(after, at_most)`, `again(waits)`, `within(limit)`. One thread sleeps until the soonest item, and items near each other run together. What a part of the app owns goes when it does.

It replaces `packages/uplink_crypto/lib/save_timer.dart` (45 lines), `PacedTimer` in `lib/app/app_seen.dart:76-122` and again in `lib/inbox/office_runtime.dart:25-55` (78), `lib/desktop/wake_watch.dart` (59), and three openers of a WebSocket with a time limit, in `lib/api/remote.dart:145`, `lib/desktop/link/relay_socket.dart:81` and `lib/net/tunnel/hop_bridge.dart:105` (89). The Rust for it is a guess of 250 lines, so the saving is nothing at first. It grows as each engine brings its timers along and some 23 formulas for waiting before another try become one. The app has the right pattern in places, one timer set for the soonest item (`lib/net/name_watch.dart:457`), where `lib/chat/scheduled.dart:129` looks every 15 seconds.

What must stay: which work stops when the app is put away, and that it runs once on coming back; and Android's own jobs and alarms, which start a closed app.

### 4. Signed forms

Uplink signs text, so two devices must write the same thing to the letter. "JSON with its keys in order" is written eight times in the app, the packages and the relay, by four rules. A fifth, flat form signs a circle's admins.

| Rule | Where |
| --- | --- |
| Top level only in order, `sig` left out | `lib/circles/circle_relays.dart:500`, `R/circle_grants.dart:54` |
| Every level in order | `lib/files/files_model.dart:525`, `lib/relay_host/manage.dart:40`, `R/manage_link.dart:24` |
| Every level, a fraction refused | `packages/uplink_plugin_kit/lib/canonical.dart:19`, `R/market_pack.dart:105` |
| Every level, a fraction written as `f` and its bits | `lib/voice/space_seals.dart:143` |
| One flat map in order | `lib/circles/circle.dart:408`, `R/hub.dart:1876`, `R/circle_grants.dart:138` |

None can change, because devices in use check them. So the core gets five named functions, not one, and one function for each signed statement that writes its exact bytes. Three traps to test: a browser writes `1.0` as `1`; Dart orders keys by UTF-16 and Rust by UTF-8, which differ for some emoji; and half of a surrogate pair is a string in Dart and not in Rust. Some things are signed in the order the code writes their fields, not in alphabetical order. A space's roster is one (`lib/voice/roles.dart:271-283`): each check writes it again from what was read, its fields in a fixed order, its maps and sets sorted, and what a newer build added to a role kept (`:110`). The core has to write those same bytes.

The app's five writers are 90 lines. Interface: `form_*(value)` and `statement_*(fields)`, each giving bytes at once, with nothing from the host.

### 5. Signed requests

An HTTP request to a relay is signed over its method, path, time and the hash of its body. Nine places in eight files build that by hand, with their own sending and reading: `lib/net/relay_rewards.dart`, `lib/vpn/vpn.dart`, `lib/souls/souls_send.dart`, `lib/stardust/stardust_bridge_api.dart`, `lib/files/files_api.dart`, `lib/files/deal_link.dart`, `lib/market/market_api.dart` and `lib/feedback/feedback_api.dart`. That is 354 lines, counted by function. They differ in the first word signed, how long to wait, how much to read, and the headers beside the signature: files and market calls can also send the body's hash and length ahead (`lib/files/files_api.dart:94-96`, `lib/market/market_api.dart:303-305`), and files calls send the space's token. One function with those as fields would be about 100.

It also cures slow signing in a browser for every request at once, since one place can ask WebCrypto. Interface: `sign_request(kind, method, path, body_hash)`, giving the headers. From the host: the clock and the key. The first words, the names of the headers and the order of the signed lines stay as they are. It needs no HTTP client in the core, so it can go early.

### 6. Message types

Says once what Uplink's messages look like. Today there are about twelve hand-written wires, among them the relay's hub, its directory (at least 83 kinds of message), the sealed envelope, circles, spaces, calls, the link to a phone and the helpers' lines. The hub's reader is 316 lines (`lib/net/hub_carrier.dart:667-982`). It tells packets in bytes apart by their first byte, and the hub's own words by a chain of `else if` over which keys are there, whose order matters.

This is a part of its own with no sockets in it, so that the app, a browser and the SDK's Rust could share it. The core's `native/core/src/wire.rs` is something else: it joins two halves of one build. Network messages join builds of different ages, and need the opposite rules:

- A kind nobody knows is dropped without a fuss.
- An unknown field is kept when the message is stored or passed on.
- A field that makes no sense loses that field, not the message.
- What is signed is checked over the text as it came.

One change to the protocol is worth making alongside. Most directory questions carry no number, so a second question of the same kind fails (`lib/me/me.dart:722`) or waits its turn (`lib/account/account.dart:1518-1530`). Only the synced records carry one, `rid` (`R/handles.dart:1073-1092`). Giving `rid` back with every answer needs one counter for each connection, shared by everyone who asks, and the number has to survive being passed to a second relay. The relay's half is small and should ship first.

The size is L because most of these wires have no recorded examples, which have to be made first.

### How others have done this

From these projects' own repositories and write-ups. None was run.

| Who | What they did | What to take |
| --- | --- | --- |
| Air, a messenger with Flutter over Rust, the closest match | Rust keeps a window of pages of 64, at most 640, and sends reload, splice or patch with a revision. About 50 lines of Dart apply it | The shape of unit 1. Theirs only logs a missed revision. Ours should read again |
| White Noise | Sends the whole bounded window each time | The simplest thing that works. Start there |
| Delta Chat | One Rust core under several apps. Events are numbered, and a full queue says so. The C header stayed when C became Rust | Say when events were lost. Change what is behind a door, not the door |
| Element | Wrote a new mobile app beside the old one, and had two in the shops for more than two years | No second app |
| Signal | Ran old and new side by side only for harmless checks. The library grew from 1.08 to 10.15 MB | Watch the size in every build |
| Firefox passwords, 2026 | Moved 23.5 million profiles at once and switched it off the next day. The way back hid new passwords | Try the way back before it is needed |
| Ente | Moving a Flutter app to Rust in the open. Eight moves added 1,457 lines in all | Count every language, not only the Dart that went |
| Dropbox, Slack | Gave up on shared C++: the seam was paid for, and most code never moved | Move whole paths, not single functions |

### Rules for every move

1. One owner at a time. Never two writers of one file or table.
2. The same format first. A new format is a move of its own.
3. Whole paths, so data does not cross and come back.
4. Run old and new side by side only where the work changes nothing outside.
5. The old copy is frozen on the day the new one ships, with a date to go. Set it in days and in people updated, not releases: there were 33 version tags between 18 and 25 December 2026.
6. A retreat costs a release today. Updates only go up (`lib/desktop/updates.dart:436`), and no switch set from outside was found.
7. Read back, compare, then delete, as `lib/standalone/standalone.dart:152-169` does. The app once shipped a split history and took it back (`lib/standalone/store.dart:83`).

## What stays in Flutter or with the system

- **Drawing, scrolling, animation and their 18 timers.** They are not slow because of Dart.
- **The system's clocks for a closed app**, foreground services and a call's wake lock. Only the system can start a process.
- **A browser's signing and secure store.** The key is one the page cannot read out, and WebCrypto is quicker than anything the app could bring.
- **Plugins for camera, notifications, purchases and media.**
- **The relay.** It is a Dart program that takes no fetched packages (`services/relay/pubspec.yaml`). It shares examples with the core, not code, unless the owner decides otherwise.
- **The networks' helpers.** 47,429 lines of Go without third-party code, built on libraries that exist only there.

## Said more than once

**Where two copies are tested against the same examples, they agree. Where they are not, several have drifted.**

| What | Copies | Do they agree, and which is right |
| --- | --- | --- |
| Automod | App and relay, 1,439 lines each; the SDK in Rust 2,423, Go 2,207, Dart 1,340, TypeScript 806 | App and relay to the byte, held by a test. All share one file of examples |
| A space's chat | App about 7,800 lines; the SDK's Rust about 8,700 | 13 kinds of packet are shared, of 31 and 29. The largest twin (spaces chapter) |
| Signed statements | About 17, in app and relay | Examples on both sides for three: home, move and names on chain |
| `guard.go`, `seal.go` | 183 lines in ten helpers, 151 in eight | To the byte, held by `native/bridges/tool/same.sh` |
| Swift for Mac and iPhone | Seven files, 1,832 lines | To the byte (platforms chapter) |
| Marks in a notification | `lib/chat/message_format.dart:378`, `K/MarkdownPlain.kt` | No. `__bold__` is bold in the app and left as typed in a notification. The app is right |
| A face's colour | `lib/ui/common/avatar.dart:50` by address; `K/Notifier.kt:137`, `K/WidgetArt.kt:171` by name | No. One person can have two colours. The app is right |
| The last ten digits of a number | About 15 places | Not for short numbers and business names |
| Where a link ends | About 9 patterns | No. `lib/chat/links.dart` is right |
| File sizes | Ten functions | No. Five count by 1,024 and five by 1,000 |
| Reserved usernames | `R/handles.dart:1265`; no list in the app (`lib/me/me.dart:1590`) | No. The app can offer a name the relay refuses. The relay is right |

The records that an account's devices merge carry the same danger. They are 3,017 lines in five files (`portable_sync`, `shared_choices`, `shared_parts`, `curl_sync`, `synced_sign_in`), and builds of different ages merge them. A tie is settled by comparing JSON as text, and places in the record are only added at the end. The keys chapter has them as units 10 and 11.

## Can go today

None of this needs Rust. Each was checked in the working tree. Other dead code is in the other chapters.

| What | Lines | Why it is safe |
| --- | ---: | --- |
| The app's `lib/automod/automod.dart` and its word list, by importing the relay's | 1,444 | The same byte for byte, importing only `dart:convert`, and the app already depends on `ghost_relay` (`pubspec.yaml:55`). One test forbids that import outside `relay_host_io.dart` (`test/source_guards_test.dart:252`) and must allow this file. Build for a browser once before merging |
| `lib/market/team_protocol.dart`, the same way | 29 | The same as `R/market_team_protocol.dart` |
| `guard.go` and `seal.go` once, as a module the helpers share | 2,704, or 4,938 with their tests | Held equal today. It changes every helper's version (`tool/lib/helper_pins.mjs:69`), so do it with a helper release, and make the version cover the shared folder |
| The three WebSocket openers as one function | about 55 | The same code but for its messages, and what `hop_bridge.dart` does when nothing opens |

## In a browser

The platforms chapter has the sizes and the start. What matters for these units:

- There are two copies of the core, one in the page for what is answered at once and one in a worker (`native/core/dart/lib/src/door_web.dart`). They share nothing, so whatever keeps state must live in the worker.
- With the headers the page is sent (`tool/web/headers.json`) threads cannot share memory, so the core has one thread there and must never wait.
- The ready-made bridges do less: `flutter_rust_bridge` would run only on the page's own thread, and UniFFI's Dart does not reach a browser.
- `uplink_core.wasm` is fetched by a fixed name, while `main.dart.js` carries a hash of its content. A browser that holds one old and one new stops at the contract check. Naming both the same way ends that.
- No figure exists for a page of rows through the worker.

## How it would be tested

There are 13 files of shared examples: six in `test/`, six in `test/vectors/`, and `native/core/fixtures/search_v1.json`, read by both Rust and Dart. Five are kept in two places and copied by hand. Kotlin's tests read some of them, but no workflow runs those tests (`docs/app/desktop.md:312` gives the command). `tool/perf/core_bench.dart` times the core's calls, and `debugCoreInline` answers them in place inside a test. To add, in this order:

1. Recorded examples of real messages, made by today's Dart from made-up accounts: a file for each wire in unit 6, and one for each signed form and statement. This comes before any Rust. Platforms unit 2 gives them one folder.
2. Kotlin's example tests in a workflow.
3. A test host for units 2 and 3: a clock the test moves, random bytes it gives, and "do all that is ready now". An answer through a port does not arrive in the body of an ordinary widget test, and 622 test files have one.
4. For unit 1: lose an event, fill the queue, open two listeners, close one while it is being told. The list must come out as one read fresh.
5. Random input to old and new while both exist, then to the Rust alone.
6. A limit on the library's size. The three libraries were 32.8 MB in the installed Mac app (0.16.6, both processors), 27.6 of it the direct-connection one.
7. A speed check that runs the core's bench. The one in the workflow draws screens under the test runner (`.github/workflows/pr-ci.yml:485`), which overstates Dart.

## Not looked at

- The whole app has not been measured since its two small Rust libraries were folded into one core. No real phone and no browser was measured for this chapter.
- One real installed copy was last profiled at 0.15.14, where the day's summary took 21 to 32% of the UI thread's busy time at rest. That has changed since, unmeasured.
- 240 spaces opened at once, and automod's cost a message, have no number.
- The browser extension, the website's JavaScript and the SDK's Go and TypeScript were counted, not read.
