# Keys, encryption and the account

This part makes and keeps every key a person has, seals and opens what they send, signs what they say, and holds their account: its words, its backup, its devices, its profile and the record those devices share. It is 19,180 lines of Dart: 10,643 in `lib/account`, `lib/me`, `lib/invites` and `lib/souls`, 4,880 in the public package `packages/uplink_crypto`, and 3,657 in files elsewhere that are the same work (space signatures, circle keys, the desk link, automod, rosters). About 16,450 of them could leave Dart through the units below, and another 1,413, Stardust and names on chain, belong to the money chapter. The most useful thing to know is that nearly all the time goes in one primitive. A P-256 operation costs 1.1 to 2.8 ms in compiled Dart and 0.03 to 0.1 ms in Rust. Signing, sealing or opening a private message, and handing on a circle's key are each one to a few of them. Moving that first unit (2,117 lines) gives almost all the speed. The rest is worth moving because it is written several times or because another face would need it.

Line counts are `wc -l` over the working tree on 25 December 2026. Already in the core, so not planned here: friends' route keys (`native/core/src/keys.rs`), file sealing and checksums (`files.rs`), and the JPEG searches for profile pictures.

## The units

| # | Unit | Dart lines | Other lines it ends | Why | Size |
| --- | --- | ---: | ---: | --- | --- |
| 1 | Curve, hashes and seals | 2,117 | | Speed and one copy | L |
| 2 | Account keys and backups | 1,165 | 171 (JavaScript) | Speed and one copy | M |
| 3 | Space seals | 504 | | Speed and one copy | M |
| 4 | Packets and seen lists | 570 | | Another UI needs it | M |
| 5 | Forward secrecy | 1,173 | | Speed and one copy | L |
| 6 | Circle and blend keys | 1,085 | | One copy, some speed | L |
| 7 | Desk link and API seal | 328 | 193 (Kotlin) | One copy | M |
| 8 | Automod and rosters | 1,740 | | One copy | L |
| 9 | One relay ask | 245 | | One copy | S |
| 10 | Shared record | 1,560 | | Another UI needs it | L |
| 11 | Lists, blob and slots | 410 | | Another UI needs it | M |
| 12 | Account and QR sign-in | 2,310 | | Another UI needs it | XL |
| 13 | Own profile and names | 2,144 | | Another UI needs it | XL |
| 14 | Starting over, invites, strangers | 1,249 | | Another UI needs it | L |

These add to 16,600. The 16,450 above takes off 150 lines, a guess, for the thin Dart face the package keeps. Units 10 to 14 also leave a mirror in Dart for screens to read, which nobody has sized.

## What costs time today

Medians below are from a quiet Apple M5 on 25 December 2026, compiled Dart against the RustCrypto crates the core already uses. The programs are not in the repository; they should join `tool/perf/core_bench.dart`.

| Operation | Dart | Rust |
| --- | ---: | ---: |
| New P-256 key with its public half | 2,535 µs | 24 µs (the public half only) |
| Agree on a key | 2,795 µs | 97 µs, or 102 µs called from Dart |
| Sign 300 bytes | 2,558 µs | 29 µs |
| Check a new signature | 1,065 µs | 103 µs |
| Check one seen before | 0.6 µs | not needed |
| Seal 300 bytes | 6.2 µs | 0.18 µs |
| HKDF, one key | 1.4 µs | 0.17 µs |
| Recovery words to their seed | 108.5 ms | not measured |

An empty call into the core costs 0.01 µs, so the seam is not a cost here. On a loaded Mac the same Dart took 8 to 11.5 ms an operation and the seed 319 ms (`docs/reports/performance-audit-2.md:225-231`; its AES and SHA-256 figures are from before the package's own AES). Nothing in this chapter has been timed on a real phone.

Worst first:

1. **Signing in a browser, on the page.** About 57 ms in Dart against 0.30 ms by the browser itself (Chrome, pull request 2042). `signSeal` asks the browser only where the signer is a `KeysSigner` (`lib/voice/seal_check_web.dart:77-88`), and the app's own signer is `_PhoneSigner` (`lib/net/net.dart:1856-1864`), which ends in Dart at `lib/standalone/standalone.dart:530-531`. So every message, edit, vote and reaction in a space, every signed Files request and every greeting to a relay holds the page. Only My files (`lib/files/drive.dart:72`) takes the quick way. `docs/security/forward-secrecy.md:503-508` says otherwise and is out of date.
2. **Private messages in a browser, on the page.** `sealAway` and `openAway` hand the work to an isolate (`forward_secrecy.dart:623-658`). A browser has none, so each call fails to start one and then does the work in place. A message to two devices is one new key and two agreements. Estimated at 40 to 170 ms, never measured.
3. **Seeds on the screen's isolate.** `Account.draft` (`lib/account/account.dart:246-249`) and the recovery steps (`lib/account/recovery.dart:136, 139, 181, 300, 333, 334`) work out one or two seeds each where the screen is drawn, 108.5 ms apiece. A Mac asks the system instead, except at `:300`. Rare, but a visible stop.
4. **Signing on a computer or an iPhone.** 2.6 ms on the screen's isolate for everything signed (`standalone.dart:530-531`, `lib/desktop/own_calls.dart:228-229`). Android signs in Kotlin, off that thread.
5. **Checking a space's live signatures.** Fewer than eight at once are checked on the screen's isolate (`lib/voice/seal_check_io.dart:17-26`), 1.1 ms each. More go aside, and a browser uses its own. In a sample of the whole app in use, `checkSeals` was 59 of 1,614 main-thread samples, 3.7%.
6. **Handing on a circle's keys.** `CircleKeys.handOnSince` (`lib/circles/circle_keys.dart:657-667`) makes a box for each change of key the other device missed: a new key and an agreement, some 5.3 ms, on the screen's isolate (called at `lib/circles/circles.dart:3059, 3402`). A device that missed ten costs the one that answers about 53 ms. Worked out, not timed.
7. **Forward secrecy on devices.** On its own isolate, so the screen is safe. Two devices take 7.8 ms, 10.7 ms with ML-KEM in Dart (`docs/security/post-quantum.md:168-169`). Opening the newest kind of packet also works out the prekey's public half again (`forward_secrecy.dart:731, 758`), one operation a message that need not happen. An iPhone does ML-KEM in Dart, because the library that has it is not in that app. That Dart takes 1.1 to 1.8 ms each on a Mac (the same page, `:167-168`); no iPhone was timed.
8. **Passwords.** Argon2id at 64 MiB and three passes took 1.3 s on a loaded Mac, aside. A person waits for it.

**Speed is not a reason to move** circle and space packets (one HKDF and one AES pass, 5 to 8 µs for a line), the account's steps, the shared record, the profile, sign-in by QR code, or automod on live messages (12 of the same samples, 0.7%). What people wait for in the account is the relay.

Not timed: the safety number (5,200 rounds of SHA-512 a side on the screen's isolate, then remembered, `lib/friends/safety_number.dart:32-54`), the pass over every shared part after a choice changes (`lib/account/shared_choices.dart:387`, at most once in 350 ms), and `Me.picturesPast` (`lib/me/me.dart:1265`), which parses a JSON list of up to six pictures in base64 at each read (the pictures themselves are not decoded), twice or more in one build of the profile page. A kept list cures that one without Rust.

## What moves into the core

The host gives the core these things, for every unit: a store for secrets that can answer "locked", a signature where the host keeps the key, random bytes (replaceable in tests), the time and a wake-up, ordered whole-file writes, a hub connection, and a notice that the app is being put away. The core has no events yet. Units 1 to 3 do not need them. Every unit after that does.

### 1. Curve, hashes and seals

One module for P-256, HKDF, HMAC, SHA-256, AES-GCM, SHA-3 and ML-KEM. It replaces `crypto.dart`, `p256_check.dart`, the three `fast_gcm` files, `ml_kem.dart`, `keccak.dart` and the three `ml_kem_native` files. ML-KEM comes over from `native/p2p/src/mlkem.rs` (388 lines on libcrux), which gives the iPhone native keys for the first time.

- **Answered at once:** `sign`, `verify`, `agree`, `new_keys`, `public_of`, `is_point`, `hkdf`, `hmac`, `derive`, `seal`, `open`, `kem_keys`, `kem_wrap`, `kem_unwrap`. **Aside:** `verify_all`, and `route_keys`, which is there.
- `native/core/Cargo.toml` pins `p256` with `ecdh` only, so `ecdsa` has to be added.
- On Android the identity key is Kotlin's: `E2e.kt` keeps it, sealed under a keystore key, and SMS encryption uses it too. Until that moves, signing has two steps there: the core says what to sign, the host brings the signature. Later units should allow for that from the start.
- **Stays exactly:** ids (the first 16 bytes of the SHA-256 of the 33-byte key), conversation and route keys and every label in them, signatures as r then s in 64 bytes, and which signatures and keys are taken.
- Eight files in `lib/` use `FastGcm` directly and some getters check signatures as they are read (`circle.dart:423, 517`, `roles.dart:267`), so checking must be answerable at once. The Dart goes when those callers have moved.

### 2. Account keys and backups

Words, seed, address, identity, password key, both backup forms, the sealed invite. It replaces `account_crypto.dart`, `bip39_words.dart`, the Argon2 and gzip shims, `apple_seed*.dart`, `identity.dart` and `invite_seal.dart`, and ends `web/argon2id.js` with its two build scripts.

- **Commands:** `account_new`, `account_from_words`, `password_key`, `backup_seal`, `backup_open`, `account_sign`, `bind_proof`, `invite_seal`, `invite_open`. All aside but the signing.
- **Stays exactly:** the two backup forms (`k` of `argon2id` or `seed`) and what they are bound to, the short JSON names inside, the gzip, the labels, the path `m/44'/60'/0'/0/0`, the Argon2 bounds (64 to 256 MiB, 3 to 10 passes, 1 to 4 lanes), and scrypt at 2^14/8/1 for an invite.
- WebAssembly does not give memory back, so Argon2 needs a worker that ends with the job. The money chapter's chain signing would share its secp256k1.

### 3. Space seals

What is signed in a space, in both forms (the app's `sl`, `sh`, `se` and the SDK's `sg`), and the checking of many. It replaces `lib/voice/space_seals.dart` and the three `seal_check` files, which circle keys and Files also use.

- **Calls:** `seal_bytes`, `seal_check_all`. The 4,096 answers it remembers move with it.
- **Stays exactly:** the canonical JSON (keys in UTF-16 order, whole numbers as digits, others as `f` and 16 hex), the SDK's signature checked over the packet's own text, and a message shown first and taken out if its signature fails. A checker that breaks is asked again and never read as "false".

### 4. Packets and seen lists

The packet's frame, joining pieces, and the lists of what has been seen: `packet.dart`, `seen.dart`, `save_timer.dart`. It goes with the network chapter's switchboard, not before it.

- **Interface:** `packet_wrap`, `packet_parse`, `join`, `opened`, `seen` (fresh, before, too old, too new), load, save, close, wipe.
- **Stays exactly:** the first byte, the 23-byte head of a piece, the limits in `packet.dart`, and the files `seen_env`, `seen_env_<day>`, `seen_env_tail`. The long file is written before the tail is emptied.

### 5. Forward secrecy

`forward_secrecy.dart` whole: prekeys, what each device of each person has offered, sealing, opening, and the marks of what was opened.

- **Interface:** `fs_seal`, `fs_open` (opened, seen, bad, lost), `fs_heard`, `fs_bundle`, `fs_targets`, `fs_state`, `fs_forget`, and an event when a new prekey is due.
- **Stays exactly:** the three layouts and their labels, a new prekey every 6 hours kept 38 days, 8 devices, 5,000 marks, `fs_seen` and its short list `seen_env_tail_fs` (the newest marks, 256 at most, written into `fs_seen` before the short list is emptied), each a JSON list of pairs. A new prekey is in the secret store before it is offered. Answers come back in the order asked, as today's one isolate gives them. `aside` has several threads, so this unit needs a queue of its own.
- In a browser it runs in the core's worker, which ends the second path in the list above.

### 6. Circle and blend keys

`circle_keys.dart` (913) and `BlendKeys` (`lib/circles/blend.dart:583-754`): the key of each epoch, the box for each device, sealing and opening under the right one.

- **Interface:** `epoch_new`, `epoch_boxes`, `epoch_take`, `epoch_hand_on`, `circle_seal`, `circle_open` (with "stale" said and left to the caller), `newest`, `forget`.
- **Stays exactly:** `GE1` and `GB1` heads, two minutes of grace, and which of two keys for one epoch wins: in a circle the lower commitment (`circle_keys.dart:326`), in a blend the key the host's record names (`blend.dart:640-664`). Each class also keeps its own rule for when it seals nothing. The two have different rules for where no key is held, on purpose. Port each as it is.
- It needs a small reader of the circle's manifest.

### 7. Desk link and API seal

`lib/desktop/link/crypto.dart`, `DeskCrypto.kt` and `lib/api/seal.dart`. Kotlin can call the core with no Flutter running (`Core.kt`), so both halves become one. `test/desk_vectors.json` already holds them to the same bytes. The labels, `GHOSTPAIR1:` and the order of the nonces stay. `E2eCrypto.kt` does not go with it: it also seals SMS.

### 8. Automod and rosters

The SDK's Rust already has both (`core/src/automod.rs`, 2,423 lines, and `roster.rs`, 899). The app would take them in place of the engine in `lib/automod/automod.dart` (about 1,250 lines after the types), `automod_signed.dart` (168), `Roster` in `lib/voice/roles.dart:163-367` (205) and `web_roster.dart` (118).

- **Interface:** `automod_check`, `automod_check_name`, `roster_read`, `roster_role`, `rules_read`. The word rules depend on nothing here and could go at any time.
- The SDK's modules import one another in a ring, so the message type and the signed packet have to come out of `chat.rs` first. It also pins older `sha2` and `aes-gcm` than the core, keeps JSON in insertion order for the whole program, says its errors as sentences, and is a second library called `uplink_core`.
- Two things would be slower than today unless mended: `role_of` checks the grant's signature each time (`roster.rs:331-366`; the app remembers it), and `messages()` copies up to 5,000 (`chat.rs:2549`).
- The rest of the SDK's chat (`chat.rs` and `chat_members.rs`, 6,226 lines, or 5,154 without the tests in the first) belongs to the spaces chapter. It speaks a dialect of the app's protocol and is not a drop-in.

### 9. One relay ask

Four ways to ask the relay and wait (`lib/account/account.dart:1445-1558`, `lib/me/me.dart:416-456` and `717-757`, `lib/invites/invite_relay.dart`) become one `ask(what, wait)`. The relay repeats a request's number only for kept lists, the blob, the slots and one read (`services/relay/lib/handles.dart:1079, 1092`). For the rest, one ask of a kind at a time has to stay until every relay does.

### 10. Shared record

The record the account's devices keep the same: `shared_choices.dart`, `shared_parts.dart`, `standings.dart`, `own_things.dart`, with `PortableDocument` from `lib/plugins/portable_sync.dart`.

- **Interface:** `record_changed(part)`, `record_read`, `record_state`, and an event for each part another device changed.
- **Stays exactly:** lines named `own:<part>:<line>` with `n`, `d`, `value`, `at`, numbers of slots only ever added to, the limits of 88,000, 8,000 and 24,000, and lines this build does not know going back untouched.
- Its three `lib/ui` imports (`shared_parts.dart:34-36`) have to go first. A part can move only when the core holds its data, so the frame moves first and most parts stay callbacks into Dart for long.

### 11. Lists, blob and slots

`lib/me/me.dart:758-1167`: reading, merging and writing the three sealed things the relay keeps for an account. Commands `kept_read`, `kept_write`, `slot_read` and `slot_write`, event `kept_changed`. The browser extension writes the blob too, so its layout and its counter rules stay exactly as that file has them.

### 12. Account and QR sign-in

`account.dart` without its asks (1,740), `lib/account/handover.dart` and `handover_hub.dart` (570). Commands to make an account, sign in by password, words or another device, resume, refresh, set or change the password, list and remove devices, approve with the words, and sign out. Events for the state, and for a device asking.

- **Stays exactly:** the order of the steps, written in the comments of `create` (`:260-288`) and `finish` (`:582-628`). The new device number is kept first (`:267, 592`), then the device is put on the relay's list, and only then is the rest kept here. Where a signed-in device reads the account's keys, seals the backup again or takes in the relay's copy, the code asks whether it is still in that account (`_in`, `:677, 689, 728, 763, 805, 814`). Those checks move with it.
- It touches friends, circles, files, folder sync, network sign-ins and the network. It moves late, and whole.

### 13. Own profile and names

The rest of `me.dart` (1,722) with `own_links.dart`, `pictures.dart`, `verified_numbers.dart` and `lookup_budget.dart`. `Me.instance` is used 417 times in `lib`, 269 of them in `lib/ui`, and tells its listeners from 29 places. A mirror with the same getters comes first, so screens and tests need not change on the same day. Pictures should cross by hash and be fetched once.

### 14. Starting over, invites, strangers

`recovery.dart` with its world (590), pending and text invites, the link relay's marks and `strangers.dart` (659). Recovery's record of steps (made, switched, done) is what lets a person go on after the app stops half way. It keeps its names and order.

## What stays in Flutter or with the system

- **The platform's store for secrets:** Android's keystore, the Keychain, DPAPI, Secret Service, and a browser's own key. The core asks for a secret by name.
- **Prompts.** Passkeys, security keys, fingerprints, the camera for a QR code.
- **WebCrypto for file runs in a browser** (the `file_seal` family, 260 lines), until the core's worker has been timed against it.
- **Choosing and cropping a picture** (`picture_make.dart`, 403 lines), which needs the platform's decoder. Writing an animated cut still runs in Dart on the screen's isolate. Rare, not timed.
- **The look of what people wear** (about 300 of `cosmetics.dart`) and the network marks.
- **The relay's own Dart crypto** (987 lines by a reader's count).
- **A thin Dart face.** 371 test files and 130 files in `lib` import the package. `hex`, `randomBytes`, `sha256` and the id of a key keep their names.

## Said more than once

| What | Where | Do they differ? |
| --- | --- | --- |
| P-256 | pointycastle and the package's own check in Dart, WebCrypto, Android's, the core, the SDK, the relay | Same answers. The core agrees only, so far |
| ML-KEM and SHA-3 | 822 lines of Dart, libcrux in `native/p2p` | Same, held by vectors |
| AES-GCM | Two in Dart, WebCrypto, the core, the SDK, Android's | Same |
| Conversation key | Dart, `E2eCrypto.kt:100`, the core, the SDK | The core's goes one step further, to the route key |
| HKDF | Three times in Dart | Same |
| A box sealed by hand (nonce, bytes, tag) | Eight places in Dart | What they are bound to differs, on purpose |
| Sealing under Android's keystore | `E2e.kt`, `Desk.kt`, `AccountVault.kt` | Same shape. `AccountVault.wrapKey` takes any key's name |
| Desk link | Dart and Kotlin | Same bytes. Kotlin returns the next link's key apart and cuts a computer's name to 60 letters |
| Its own agree, HKDF, hash and hex | `lib/desktop/link/crypto.dart:30-107` beside `NetCrypto` | `NetCrypto` is the one to keep |
| Name and number rules | `me.dart:95-156, 1590-1593` and the relay's `handles.dart:1242-1300` | The relay also has its reserved names |
| Shop prices | `cosmetics.dart` and the relay's `handles.dart:462-499` | Equal today. No test compares them |
| Automod | App and relay (the same file), the SDK in Rust, TypeScript, Go and Dart | App and relay equal. The words are equal in app and SDK |
| Ask and wait | Account, profile, invites, homes, relay host | Waits and errors differ, so not a straight swap |
| Space packets | App and SDK | A dialect each: `sl` and `sg`, history, reactions and pins shaped differently, 4,000 UTF-16 units against 4,000 characters |

About 17 signed statements are written out in both the app and the relay. Vectors on both sides exist for three: the home record, the move and the name chain. Friends and circles are kept twice for an account, whole in the backup and as names in the shared record.

## Can go today

Checked by searching `lib`, `packages`, `services`, `android`, `native`, `tool` and `test`. Each is used by tests alone, by nothing, or past its date.

| Path | Lines |
| --- | ---: |
| `lib/account/account.dart:386-391` `findByName` | 6 |
| `lib/me/me.dart:874-876, 879, 893` `listsLocked` | 5 |
| `lib/circles/circle_keys.dart:646-650` `handOn` | 5 |
| `packages/uplink_crypto/lib/packet.dart:190-197` `PartJoiner.add` | 8 |
| `packages/uplink_crypto/lib/account_crypto.dart:293-294` `sealWithPassword` | 2 |
| `packages/uplink_crypto/lib/keccak.dart:112-114` three one-shot hashes | 3 |
| `packages/uplink_crypto/lib/forward_secrecy.dart:454-455` `canSealTo` | 2 |
| `forward_secrecy.dart:145-154, 478, 481` and the `unnamed` test in `:482`: the copy for older builds, whose date was 20 December 2026. `needsOld` itself stays (`lib/net/switchboard.dart:454` calls it), and the tests that set the date go with it (`test/friends/forward_secrecy_test.dart:807-892`) | about 12 |
| `DeskCrypto.kt:66, 99-108` `privateFromScalar`, `offerText` (move to the test) | 11 |
| Four `PR*.md` at the root of the SDK's repository | 564 |

Small mends that need no Rust, the most useful first:

1. Sign through WebCrypto in a browser's `netSign`, with the helper that `signSeal` already has.
2. Work out seeds aside in `Account.draft` and the recovery, as `_readSyncKeys` does.
3. Hand the prekey's public half to the opener.
4. Turn `offThread` off in a browser, so it stops trying to start an isolate each time.
5. Use `NetCrypto` in the desk link (about 75 lines), one helper for a sealed box (about 40), one check that an ML-KEM key fits (about 15).

## In a browser

All of it runs on the page, in Dart compiled to JavaScript, except checking signatures and file runs (WebCrypto) and Argon2 (its own worker: 37 s on the page, about 1 s there). The core is there already as WebAssembly: one copy in the page for calls answered at once, one in a worker for the rest, `native/core/web/uplink_core.js`. The file is 1,585,446 bytes, or 546,381 after `gzip -9`. ECDSA, ML-KEM and Argon2 will add to that; how much is not measured.

P-256 has not been timed in WebAssembly. Until it has, signing and checking should stay with WebCrypto, and forward secrecy, where one packet mixes many small steps, should be the first to use the worker. A page keeps no recovery words, and that must not change.

## How it would be tested

There are 34 test files, 10,158 lines, in `test/account`, `test/me` and `test/invites`, and nine more in the package. The account, approval, recovery, shared record and profile tests run against the real relay in the same process. Keep that: the core needs a hub connection a test can stand in for.

- **Vectors there are:** Argon2id, ML-KEM-768, the desk link, space seals, web rosters, moves, name chain, home record, automod, embeds. The SDK has nine files of its own. Its `vectors/README.md:9` points at `test/sdk_vectors_test.dart` in the app, which does not exist.
- **Vectors to write from today's Dart before anything moves:** words to every key, both backups, the sealed invite, the QR sign-in's frames, the approval's text and digits, a slot, a merged record, packet frames and pieces, the three forward-secret layouts, circle and blend packets and boxes, and the API seal. Each needs its random bytes fixed, which today's code does not allow everywhere.
- **Then both ways:** what the Dart sealed the Rust opens, and the other way round, before the Dart goes. An account made by 0.16.6 has to open.
- Tests that count Dart multiplications or AES calls, or stop the isolate, need replacing.

## Not looked at

- No phone was timed: not an iPhone, not Android's own key agreement at start.
- The browser figure for private messages is an estimate, and WebAssembly was not timed for anything here.
- The app's and the SDK's roster readers were compared by eye, not run on the same cases.
- About fifteen small schemes (the vault, app lock, invite words, deal links and others, 3,132 lines by a reader's count) are left to other chapters.
- The SDK's TypeScript, Go and Dart were counted and skimmed, not read line by line.
