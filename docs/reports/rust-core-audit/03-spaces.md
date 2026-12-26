# Spaces, circles and the relay

This chapter covers the chat of a space (`lib/voice`, the 21 files that are not calls, 10,197 lines), circles (`lib/circles`, 20 files, 11,996 lines) and the relay (`services/relay`, 80 files, 43,481 lines): 65,674 lines, counted with `wc`. The units below cover about 18,600 of the app's 22,200 lines, and 822 more in `lib/net`. About 17,100 lines in all would go, once the thin callers and the mirror that stay are taken off (an estimate). None of the relay should. The most useful thing to know is that speed is a small part of the case. A space and a circle are each one engine, written in Dart, run on the UI isolate, and written again in the SDK (spaces) or nowhere else (circles). They move so that there is one copy and so that another UI can have them. What gets faster is signatures and key boxes, and two of the costs below can be mended in Dart first.

## The units

"Lines" is the Dart a unit replaces, counted (unit 3 and part of 7 by the first readers), without the relay's copies. "Gone" is an estimate: lines less the thin caller or mirror that stays.

| # | Unit | Lines | Gone | Size | Why |
| --- | --- | --- | --- | --- | --- |
| 1 | Signature checks | 230 | 115 | S | Speed |
| 2 | Signed records | 536 | 450 | S | One copy |
| 3 | Relay wire | 450 | 400 | M | One copy |
| 4 | Space words and rules | 1,730 | 1,600 | M | One copy |
| 5 | Circle record and rules | 2,211 | 2,000 | L | Another UI |
| 6 | Epoch keys and invite words | 1,223 | 1,150 | L | Speed and one copy |
| 7 | Small books of a space | 1,246 | 1,150 | M | Speed and one copy |
| 8 | Space history | 650 | 600 | L | One copy |
| 9 | The space's room | 3,580 | 2,950 | XL | Speed and one copy |
| 10 | List of spaces | 1,419 | 1,200 | L | Another UI |
| 11 | The circle's room | 634 | 600 | L | Another UI |
| 12 | Circle manager | 2,783 | 2,400 | XL | Another UI |
| 13 | Blends and circle relays | 1,544 | 1,400 | M | Another UI |
| 14 | Paid, SMS and live chat | 1,233 | 1,050 | M | Another UI |

Units 1 to 3 stand alone. From 4 on, Dart keeps its copy until the room (9) or the manager (12) switches over, so most lines go at those two switches.

## What costs time today

Figures are from this audit's timings of 25 December 2026 unless marked: a quiet Apple M5, compiled code, medians. A phone and a browser were not measured. Several times more on a phone is a guess.

| | Dart | `p256` crate | `ring` |
| --- | --- | --- | --- |
| Check a signature, 300 bytes | 1.065 ms | 0.103 ms | 0.027 ms |
| Make a signature | 2.56 ms | 0.029 ms | 0.010 ms |
| Agree on a key | 2.79 ms | 0.097 ms | 0.024 ms |
| Make a key pair | 2.53 ms | 0.024 ms | with the agreement |
| Open 300 sealed bytes | 0.004 ms | 0.0002 ms | not measured |

Older notes say 3.3 ms a check, and 8 to 11.5 ms (`docs/reports/performance-audit-2.md:227`). Those came from a test build or a loaded Mac.

The hot paths, worst first:

1. **Handing a newcomer the keys.** When someone joins a circle, one member's device boxes every epoch it holds for them, straight from a timer on the UI isolate (`handOnSince`, `lib/circles/circle_keys.dart:657`). A box is a new key pair, an agreement and an ML-KEM step, about 5.5 ms by the table (reasoned). Keys are made weekly in a circle that talks, up to 1,000 devices (every 14 or 30 days above that, `renewEveryFor`), and only since 6 December 2026, so a circle holds few of them today. A year would be about 50 epochs and a stop of about 0.27 s. The cure needs no Rust: the whole loop can go through `runAside`, as `_boxesAway` (`:701`) does for a new key. `_boxesAway` itself will not do, since it takes one epoch for many devices and runs in place for fewer than two.
2. **A new key for the whole circle.** `rotate` (`:604`) makes a box a device: about 2.7 s for 500 devices (reasoned). Natively that is on an isolate and nobody waits. In a browser `runAside` runs in place, so the page stops.
3. **Checking who wrote a message.** Fewer than eight at once are checked on the UI isolate, up to about 7.5 ms in one turn (`_asideFrom`, `lib/voice/seal_check_io.dart`). More go to an isolate. A new device handed a full room of 5,000 messages spends 5.3 s of an isolate, against 0.5 s with the `p256` crate (reasoned).
4. **Writing the small books.** Every kept message changes the outbox twice, once as it goes and once as the relay confirms it (`lib/voice/hangout.dart:2991` and `:640`). The outbox is a choice named `hangout_<room>:o_v`, and only the names in one pattern may go to the small file of marks (`lib/standalone/bookkeeping.dart:39`); this one is not among them. So in the standalone store each send writes the whole record of choices, conversations included, up to twice. A paired computer's `prefs.json` holds no conversations and gathers 200 ms of changes into one write (`lib/desktop/store.dart:218`), and an Android phone keeps the choice in its own preferences (`MainActivity.kt:795`). Above 256 K characters a worker makes it (`lib/standalone/standalone.dart:359`). Its size today was not measured.
5. **Coming back to a full room.** 200 new messages into a room of 5,000 took 328 ms, and 200 it already had took 9.9 ms (test build, noisy, no signature checks in it, store in memory: `test/circles/perf_audit6_circlechat_test.dart`). What is left there is reading JSON, the automod and copying the list at each addition (`_add`, `hangout.dart:2214`). Whether packets arrive many to a turn or one was never measured, and it decides how this feels.
6. **Saying one's inbox.** Two signatures a circle at every start and reconnection (`_keysOnComing`, `lib/circles/circles.dart:3015`): about 5 ms a circle, 60 ms for a dozen (reasoned). An Android phone's keystore signs instead.
7. **One at a time.** Automod approvals (`lib/voice/space_moderation.dart:486`) and inboxes heard by an owner or admin (`circles.dart:3322`) are checked in place, one or two milliseconds each.

**Where speed is no reason.** Opening a packet is 4 microseconds and hashing it 1.4, so a full room's packets are 27 ms in all. Writing a space's whole file each time is already mended: 100 messages into a room of 5,000 wrote 165 MB before and 0.04 MB now (speed audit). A crossing into the core costs 0.01 microseconds, but a hundred rows as JSON cost 161 microseconds to make into Dart objects, 13 packed. So a core that answers in JSON would give back what it won.

**The relay is no reason either.** 16,384 deliveries of 1 KB took 153 ms in memory and 215 ms with the disk (`docs/reports/performance-audit-3.md`), about 9 and 13 microseconds each. Restoring the 16,384 after a restart took 1,658 ms in that report (16 December) and 71 ms, the median of five, a day later (`docs/reports/audit/relay.md:156`). Both are from before a change of 22 December, and why they differ is not known. Two slow-looking paths are not hot: the hash of a placed chunk never runs in a hosted relay, and the checks of a whole roster run only when a moderator deletes a file (`services/relay/lib/files.dart:895`). One thing does matter: a relay hosted by the app runs on the app's UI isolate (`lib/relay_host/relay_host_io.dart:690-800`). The cure is a program of its own, still in Dart. Smaller gains, also in Dart: frames built from list literals (`fed_rooms.dart:98`, `:191`), hop chunks copied twice (`hop_link.dart:160`, `:229`), and one link frame that names many guests, which changes the protocol.

## What moves into the core

The core today has search, history, text, pictures, recordings, files, keys and updates. It takes a request and gives an answer (`docs/development/rust-core.md`). Four things are missing that this chapter needs:

- **Events.** Nothing lets the core speak first, and a room must.
- **Order.** `aside` calls may be answered in any order. The packets of one room need a queue of their own, and it may never drop one.
- **Curves and randomness.** `p256` is built with `ecdh` only and needs `ecdsa`. There is no source of random bytes and no PBKDF2, and ML-KEM lives in `native/p2p`.
- **A way back after a fault.** In a browser a fault makes a new copy that has kept nothing, so a room must be able to load itself again from disk.

From the host all units need the clock and random bytes handed in, a folder (in a browser an async store), and the device's signing key as a call that signs, because on Android the key stays in the keystore (`_PhoneSigner`, `lib/net/net.dart:1856`). Circle keys stay in the system's secret store. No unit should own a timer: it says when it next wants to be woken.

### 1. Signature checks

Checks a lot of signatures on the core's threads and remembers the newest 4,096 answers. It replaces `lib/voice/seal_check_io.dart` (35 lines) and the batching in `space_seals.dart:240-326` (87). The table's 230 also counts `seal_check_web.dart` (109), which stays until the core's checks are timed against WebCrypto. The circle's inbox checks and the files list use the same door (`circle_keys.dart:549`, `lib/files/files_model.dart:391`).

- Interface: `verify_many([key, bytes, signature]) -> [bool]`, aside.
- Keep: both forms of a valid signature are taken, as today, and a lot keeps its own answers until they are given, or a good message is taken out again.
- `signSeal` has two callers in the files part and stays until signing moves.

### 2. Signed records

The home record, the move statement, a circle relay's offer, grant and withdraw, and the hash of a room's name. From `lib/net/home_record.dart` (246), `lib/net/move_statement.dart` (126) and `lib/circles/circle_relays.dart:393-556` (164). Pure functions with the time handed in.

- Interface: `home_check`, `home_newer`, `move_check`, `grant_check`, `words_to_sign`, all `now`.
- Keep: every signed byte, canonical JSON included. The relay's Dart copies stay and are held by the same vectors.

### 3. Relay wire

Frame numbers, layouts, JSON messages, limits and close codes, client side only: about 450 lines of `lib/net/hub_carrier.dart`. It belongs with the connection, so do it with the routes chapter.

- Interface: `encode(ToRelay) -> bytes`, `decode(bytes) -> FromRelay`.
- Keep: a JSON message is told by which key is there, in the order the app asks today, and a raw directory answer is passed through untouched.

### 4. Space words and rules

Reading and writing the 31 kinds of packet, the message with its fields, cards, polls, the roster and its rights, the web roster, and the bytes an author signs. From `hangout.dart:3675-4320`, `message_card.dart`, `polls.dart`, `roles.dart`, `web_roster.dart` and most of `space_seals.dart`. Start from the SDK's roster and cards in Rust.

- Interface: `read_message`, `write_message`, `seal_bytes`, `read_roster`, `can(id, right)`, `tally(poll)`.
- Keep: one bad field is dropped and the message kept. Unknown fields of a roster are kept (`roles.dart:68`). Canonical JSON sorts keys by UTF-16 and writes a double as `f` and 16 hex digits (`space_seals.dart:143-199`). A message is cut to 52 KB. A copy changed for showing carries no seals, so it is never handed on (`hangout.dart:3897`).
- Do not cross into Rust for each row while Dart still owns the room.

### 5. Circle record and rules

The signed manifest, what may follow it, who may do what, slow mode, welcome notes, links and a blend's records. From `circle.dart` (1,223), `welcome.dart`, `slow_mode.dart`, `blend.dart:1-582`, and `CirclePay` in `paid_circle.dart`, which needs Keccak.

- Interface: `parse`, `follows(held)`, `apply(change) -> draft`, `may(who, space, right)`, `from_link`.
- Keep: the signature is over the text as it was written, so never write it again from fields (`circle.dart:910`). Unknown keys go first, then known ones (`:392`). There are two limits of 60,000, one in UTF-16 units and one in bytes (`:434`). Paid terms are signed in the order `o, t, c, a, p, d, pp`.

### 6. Epoch keys and invite words

One sealer for circles and blends: `circle_keys.dart` (913), `BlendKeys` (`blend.dart:583-754`) and `invite_word.dart` (138). It makes, boxes, takes and hands on keys, and seals and opens for five purposes: a circle's room, a space, files, a page's member and a call.

- Interface: `seal(circle, purpose, base, clear)`, `open(...)`, `rotate(circle, inboxes)`, `take(word)`, `owed(inbox, since)`; events key taken and key missing.
- Keep: the `GE1` and `GB1` layouts and every label. In a circle, the lowest commitment wins when two keys are made at once, and nothing is sealed while a newer epoch is known but not held. A blend has rules of its own (`lib/circles/blend.dart:583-754`): a head of 7 bytes with no commitment tag, at most six epochs kept, and two keys of one epoch settled by the host's record. The two minutes of grace (`docs/security/forward-secrecy.md:289`). Old epochs still open old Files entries, so they cannot be dropped after a month. A blend key already held is replaced only by the host's own record (`blend.dart:640`).
- The two sealers share about 50 lines.

### 7. Small books of a space

Reactions, votes, deletions, tips, names, held messages, approvals and the outbox, each with load, save and "the newest signed word wins". From `space_reactions.dart`, `space_votes.dart`, `space_moderation.dart` (886 together) and about 360 lines of `hangout.dart`. In the core they are rows, so a send writes one row (0.15 ms in its own SQLite transaction) and not the whole record.

- Interface: `take(change) -> changed`, `tally`, `reactions`, `held`, `approve`, `dismiss`.
- Keep: seals travel beside the values (`vs`, `rs`), as older apps read lists of two. The import must read every choice under its real name: `hangout_<room>:<x>_v` with `<x>` one of `o s u d i p w r rs vs t n cx`, and `hangout_<room>` with `_v _r _m _about _pin _amr _amh _ama`.
- Needs the automod engine, which exists in Rust in the SDK.

### 8. Space history

The messages on disk: `space_history_io.dart`, `_web.dart`, `space_history.dart` and `AppHangoutStore` (`channels.dart:1841-1925`). With it, six store interfaces become one.

- Interface: `append(room, rows, gone)`, `page(room, before, n)`, `checkpoint(room)`, `import_old(json, tail)`.
- Keep: at most 5,000 messages, and none older than 30 days except that the newest 300 stay however old they are (`HangoutRoom.kept`, `hangout.dart:203-219`); 300 in all in a browser. Order by time, then id. Older builds read `<room>.json` alone, without the tail.

### 9. The space's room

`HangoutRoom` with its outbox and first replay: joining, asking for what was missed, answering, admitting, signing, sending again. 45 files name it, and screens read it while they build, so a Dart mirror of 500 to 700 lines (a guess) comes back.

- Interface: commands `open`, `close`, `send`, `edit`, `delete`, `react`, `vote`, `set_role`, `set_about`, `set_pin`, `resync`; event `SpaceChanged { came, went, changed, people }`.
- Keep, above all: the relay's cursor moves only after books and messages are on disk (`hangout.dart:911`, `lib/net/hub_carrier.dart:1097`). A new message shows at once and is taken out if its seal fails, while an edit, deletion, vote or reaction waits for its check. An asker lists 2,000 ids and gets at most 1,000 messages. The lowest id answers a newcomer. A greeting goes to the newcomer alone, once in 10 s; sent to all it cost the size of the room squared. Every change makes a new `messages` list, because unread counts hang on its identity (`channels.dart:900-990`). A space left and joined again gets the same room object. Two writes of one version are settled by the signature that sorts last.
- It must also serve several rooms for one space, each with its own signer (`lib/agents/agent_voice.dart:82`).
- The SDK's room in Rust is a start, not the same thing: its history answer has another shape, it has no store, app seals, circles, polls or files, and it is tied to tokio.

### 10. List of spaces

Which spaces there are, unread marks, folders, silence, mentions, and two devices in step: `channels.dart:94-1070` and `:1192-1422`, `space_groups.dart`, `mention_alerts.dart`. `Voice` is this list and the call in one class. Part them in Dart first.

- Interface: `make`, `join`, `forget`, `silence`, `mark_read`; mirror `SpaceList`; event `Notify`.
- Keep: read marks count replies in threads, or a reply stays unread for good.

### 11. The circle's room

`CircleRoom` (`circles.dart:2847-3480`): 13 kinds of word and the timers for asking and answering.

- Interface: `heard(now, from, packet)`, `tick(now)`, `said(now, word)`, each giving a list of things to do, and `next_wake()`.
- Keep: answers are staggered by 250 ms a step, 100 packets wait for a key, and what the room keeps under the seed's key stays readable after a key change.

### 12. Circle manager

Making, joining, leaving, inviting, notes, moves of owner and the account's other devices: `circles.dart:183-2845` and `access.dart`. 38 calls to `_publish` (36 in 33 methods of `circles.dart`, two in `access.dart`) become one `change`, which saves 100 to 150 lines.

- Interface: `make`, `change(circle, Change)`, `join`, `leave`, `share`, `invite`; queries `members`, `may`; events `Changed`, `Joined`, `Removed`, `AdminAsk`.
- Keep: `circles_seen` is written before `circles`, and both before the cursor (`:2314`). A change gives up if the record moved while it was being signed (`:1447`), and in the core every change should start from the newest record. That is a rule to write and not one to copy: arranging spaces starts from the list its page drew today (`lib/ui/circles/arrange_spaces.dart:71`). A circle known only from a link is never signed over.
- The circles keep about 20 JSON choices. `lib/account/account.dart:1700-1746` names 12 of them and `lib/desktop/review_sync.dart` names 9, so both must follow any change. Move those readers in the same step.
- Switch 5, 6, 11 and 12 together, or Dart holds two models of a circle.

### 13. Blends and circle relays

`blends.dart` (812), the rest of `circle_relays.dart` (392) and `relay_offers.dart` (340). A blend's words are said in the space's chat room, so this waits on 9 as well as 12.

- Interface: `blend(circle, space, change)`, `relay(circle, change)`; events `BlendOffer`, `RelayStatus`.
- Keep: the key order of blend words, and the order of a blend's list: epoch, then the host's version, then time (`blend.dart:568`).

### 14. Paid, SMS and live chat

The rest of `paid_circle.dart` (509), `sms_space.dart` (405), `live_chat.dart` (267) and `gathering_alerts.dart` (52). The paid part goes with the wallet, SMS needs an Android host service, and none gains before messages are in the core.

- Interface: `access(circle, who)`, `receipt(circle, post)`, `live(space, now)`, `gather(space)`.
- Keep: a receipt's total only goes up.

## What stays in Flutter or with the system

- **The relay server, in Dart.** Its costs are microseconds, its files and wire are held by live relays and old apps, and 76 of the app's test and tool files use it.
- **The mirror** the screens read while they build, and all words and colours: the core gives codes, the app translates.
- **The open floor** (`open_space.dart`, 610 lines): a 16 ms step that follows keys and drawing.
- **The call half of `Voice`**, which belongs to the calls chapter.
- **Notifications, the clipboard, Android's intents, the keystore and secret store.**
- **`claude_fix.dart`** (858 lines). It drives git worktrees of Uplink's own source, so it is neither core nor face. The other three assistant files here (1,083 lines) belong to the assistant chapter.

## Said more than once

| What | Copies | Do they differ? |
| --- | --- | --- |
| A space's room | App; SDK in Rust, TypeScript, Go, Dart | Yes. The app is right, the SDK does less |
| Roster | App, relay, SDK | SDK has `also_banned` and a second form, and lacks the Listener role. The relay reads fewer fields on purpose |
| Automod | App and relay the same byte for byte (1,439 lines); SDK in Rust, Go, Dart, TypeScript | App and SDK share vectors, the relay's tests have none |
| Message cards | App, SDK | Share `embeds_v1.json`; otherwise not proven equal |
| Home record and move | App, relay | About 75 of 155 and 44 of 78 lines are equal. The relay decides |
| Room hash | `circle_relays.dart:393`, `lib/relay_host/limits.dart:139`, and twice in the relay | Same |
| Sign-in words | `hub_carrier.dart`, the relay's `hub.dart:886`, `HubPeek.kt:41`, SDK four times | Same, by reading |
| Hosted relay's limits | App, relay | The app has `storagePay` and `quick`, the relay does not |
| Handle rule | App, relay | The relay stops at 120 characters, the app does not say so |
| Secret store class | `circles.dart:3485`, `claude.dart:703`, `lib/agents/agents.dart:591`, `net.dart:1827` | Identical to the letter |

Two limits also disagree inside the relay: a grant may name 64 admins (`circle_grants.dart:37`) but be only 6 KB (`circle_link.dart:34`), which 24 admins already pass.

## Can go today

Checked by searching the checkout.

| Path | Lines | Why it is safe |
| --- | --- | --- |
| `services/relay/lib/turn.dart:69-123` | 55 | A second SHA-1; use `sha1.dart`. `turn_test.dart` changes its import |
| `services/relay/lib/circle_grants.dart:174-220` | 47 | `CircleGrantBook`, tests only; the class after it does the work |
| `services/relay/lib/circle_relays.dart:348-377`, `:518-523` | 36 | Chunk `put` and `get` that wait; the link calls the async ones. More than a dozen checks in `services/relay/test/circle_relays_test.dart` call `put` and have to move to the async ones first |
| `services/relay/lib/circle_relays.dart:658-697` in part | 40 | `held`, `circlesOf`, `_member`, and the call at `hub.dart:2786`: `copyMail` is true only in one test |
| `services/relay/lib/circle_link.dart:75-81`, `:89-95` | 14 | Two checks only tests use; move them there |
| `lib/circles/blends.dart:312-321` | 10 | `sendInvites`, tests only |
| `lib/circles/circle_keys.dart:646-650` | 5 | `handOn`, tests only |
| `lib/voice/hangout.dart:617, 620, 1367, 1370, 1373, 1456, 2306` | 7 | Names passed on that nobody reads; also half of 2303 |
| `lib/voice/hangout.dart:3811`, `space_reactions.dart:41, 73, 83`, `space_votes.dart:27`, `claude.dart:60` | 6 | Nothing, or only tests, reads them |

Worth doing in Dart now, not dead code: `handOnSince` through `runAside`; the outbox among the marks or in its own file; `Voice` in two; one store interface; one type for `SpaceAbout` and `SpacePin`; and the four roll-out switches of `CircleKeys` (`circle_keys.dart:62-87`), all on, taken out. Two comments still say a room keeps 300 packets (`circles.dart:3019`, `circle_keys.dart:168`); it keeps 5,000.

The relay also holds half of a public relay stage that nothing starts (most of `public_relays.dart:285-546`, `federation.dart:1437-1492`, `:3987-4014`). That is for the owner to finish or remove.

## In a browser

Spaces and circles work in a browser on the page's one thread, apart from the assistant and SMS spaces. The relay never runs there. Checks of messages use WebCrypto (`lib/voice/seal_check_web.dart`). The device's own message signatures do not, though that file is written for it: `signSeal` takes the quick way only for a `KeysSigner` (`:79`), and a room signs with the app's `_PhoneSigner` (`lib/net/net.dart:1856`), which ends in `NetCrypto.sign` on the page (`lib/standalone/standalone.dart:530`). One signature took 56.6 ms in Dart and 0.30 ms in WebCrypto, in Chrome (speed audit, measured on a signed request, not on a message). The cure is small and needs no Rust: sign with WebCrypto at `netSign`. Manifests, descriptions, pins, relay words and key boxes use Dart made into JavaScript too. The comments' 100 ms to hundreds for a check come from older arithmetic, and today's check has not been timed by itself in a browser.

The core already runs there as WebAssembly: `now` calls in the page, `aside` calls in one worker. So units 1, 2, 5 and 6 can serve the browser from their first day, and the boxes leave the page's thread. Keep WebCrypto until the core's checks are timed against it. The room itself needs three more things: an async store, the page's WebSocket as a host service, and a way back after the worker is replaced.

## How it would be tested

`test/voice` has 636 tests in 64 files, `test/circles` 509 in 44, and the relay 34,338 lines of its own. `test/live` runs circles, roles, paid circles and relays against real ones.

Shared vectors exist for seals, the web roster, cards, home records, moves, name chains, ML-KEM, Argon2id and the automod. None exist for the circle manifest, the epoch packet, key boxes, invite words, a blend's list, grants, or the relay's frames and JSON. **Write those first, from today's Dart**, and have the relay's tests read the ones it shares.

Then, for each unit:

- Units 2, 4 and 5: vectors, plus the same bad inputs given to both sides.
- Unit 6: a Dart circle and a Rust circle in one room, each opening the other's packets and boxes, over a key change.
- Units 9 and 12: a room of mixed builds against the Dart relay, and a stop between each two writes, as `test/circles/perf_audit6_circles3_crash_test.dart` does.
- Imports: a real folder of an older build, read, written and read again.

Measure before unit 9: 5,000 kept packets into a new phone, for total time and longest turn.

## Not looked at

- Timings on a phone or in a browser, the relay's own P-256 once compiled, and the size of the choices record.
- Some of the relay was read by headers and matched lines only: the Stardust stores, rewards, invites, relay proofs, the names chain, storage pay and the VPN parts. Three small files (`market_team.dart`, `settings_file.dart`, `web_app.dart`, 371 lines) were read by nobody.
- The SDK's TypeScript, Go and Dart were counted, not compared, apart from the automod. The website's copies are in another repository.
- How many lines the SDK's Rust room would save is not known. 1,500 is one reader's guess; the second doubts it.
