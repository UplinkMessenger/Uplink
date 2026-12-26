# The network: routes, the hub link, friends, running a relay

This part carries every packet the app sends or receives, keeps the list of friends, brings an account's devices level with each other, and lets a person host a relay. It is `lib/net` (16,253 lines), `packages/uplink_routes/lib` (2,521), `lib/relay_host` (4,773) and `lib/friends` (8,631): 32,178 lines in 97 files, about a third of them comments and blank lines. With the packet and seen-list files of `packages/uplink_crypto` (570) and `lib/vpn` (1,122), which belong with it, that is 33,870 lines. About 31,000 could leave Dart. **The most useful thing to know is that speed is not the main reason to move it.** One wait is worth curing, opening what the relay kept while a device was away, and up to half of it can be cured in Dart now. The reason to move is that a second UI would otherwise have to write all of this again.

The core cannot take most of this yet. Today it answers calls (`docs/development/rust-core.md`): it has no events, no timers, no sockets and no way to ask the app for anything. Units 1 and 2 can go without those; the rest cannot.

| # | Unit | Dart, Kotlin, Swift replaced | Lines gone for good | Size | Main reason |
|--:|---|--:|--:|:-:|---|
| 1 | Rules and signed records | 909 | 909 | S | one copy |
| 2 | One native library | 848 | 366, or 3,734 if the iPhone changes too | M | one copy |
| 3 | Relay choice | 1,534 | about 1,400 | M | another UI |
| 4 | Packets and switchboard | 2,083 | 2,083 | L | speed, one copy |
| 5 | Relay connection and dialler | 2,560 | about 1,734 | XL | speed, one copy |
| 6 | Own room and homes | 1,640 | 1,640 | L | another UI |
| 7 | Local network and LoRa | 2,355 | about 2,344 | M | another UI |
| 8 | Direct and the ledger | 5,478 | about 6,678 | L | one copy |
| 9 | People | 5,031 | 5,073 | L | one copy |
| 10 | Friend messages and groups | 2,138 | 2,138 | L | another UI |
| 11 | Own-device sync | 1,500 | 1,500 | XL | speed, one copy |
| 12 | VPN client and rewards | 888 | about 818 | M | another UI |
| 13 | Hosting and managing relays | about 2,970 | about 2,390 | L | another UI |
| 14 | Start and settings of the network | 2,290 | about 1,686 | L | another UI |

"Replaced" is counted with `wc`. "Gone for good" is what can be deleted once the unit is done, copies and binding code included; "about" marks an estimate. Kotlin files named here are in `android/app/src/main/kotlin/com/infamousvague/ghostmessaging`.

## What costs time today

Figures marked *quiet M5* come from a separate compiled benchmark, run on an Apple M5 on 25 December 2026 and not in the repository. No phone or browser has been timed.

| One operation, quiet M5 | Dart | Rust (`p256` crate) |
|---|--:|--:|
| Agree on a key (P-256) | 2.6 to 2.8 ms | 0.096 ms |
| Sign 300 bytes | 2.5 ms | 0.028 ms |
| Check a new signature | 1.06 ms | 0.10 ms |
| Seal 64 KB | 0.64 ms | 0.010 ms |

On 11 December a Mac under heavy load gave 8 to 11.5 ms each for agreeing, signing and checking in Dart, and about 5.5 MB a second for sealing. Checking has been rewritten since (`packages/uplink_crypto/lib/p256_check.dart`) (`docs/reports/performance-audit-2.md:227`).

| Path, worst first | Where and how often | Cost, and how it is known |
|---|---|---|
| Opening what the relay kept (`lib/net/switchboard.dart:324`, `:848`) | One worker isolate, one packet at a time; every sign-in and return to the app | One or two P-256 multiplications for each forward-secret packet: two where it is post-quantum and bound to its keys (friends on current builds), one for the rest, copies between one's own devices among them. About 2.5 to 5 ms on the quiet M5, 8 to 23 at the loaded Mac's rate. A hundred packets: 0.25 to 2.3 seconds. Worked out, not timed. A wait, not a stutter |
| The same in a browser (`packages/uplink_crypto/lib/forward_secrecy.dart:643`) | The page's own thread, as no isolate can be started there | Not measured. The thread that draws does the work, so here it can stutter |
| Turning the VPN on or off (`lib/vpn/tunnel.dart:146`) | UI isolate, at a tap | A name looked up with the system's blocking call (`native/p2p/src/vpn.rs:335`); stopping may wait up to 2 s. Read, not timed |
| Answering a device that catches up (`lib/friends/friends.dart:2186`, `:1329`) | UI isolate, in one block; a device asks at most every 10 minutes (`lib/friends/friends.dart:1550`) and is answered at most every 2 (`:1553`), in up to 40 rounds; a new device's first answer (`:1329`) is given once | Every row is encoded twice only to learn its size, and those that are sent once more: 132,000 encodings over six rounds for a history of 20,000 messages, by a reader's count. Not timed |
| Hosting: the pass phrase's key at start (`services/relay/lib/hub.dart:750`) | UI isolate, once a start, where installs have joined with a phrase | "A tenth of a second or so" by the comment at `lib/net/hub_pass.dart:27`. Not timed |
| Hosting: a circle's 1 MiB pieces | UI isolate, each piece | About 1.4 MB of JSON, encoded once more only to count bytes (`lib/relay_host/relay_host_io.dart:1695`). Not timed |
| Saving the friends list (`lib/friends/buddies.dart:1379`) | UI isolate, at each change | Written whole: 138 KB on one real profile |
| The hop (`lib/net/tunnel/hop_bridge.dart:145`) | UI isolate, every byte while a hop is on | No back-pressure, so a large upload waits in memory. Not timed |

Two of these have a cure in Dart. The worker that opens packets works the prekey's public half out again (`packages/uplink_crypto/lib/forward_secrecy.dart:731`, `:758`) though the app holds the public half of its newest prekey and can keep that of an older one once it is worked out (`packages/uplink_crypto/lib/crypto.dart:16`); handing it over saves about half for a packet bound to its keys, and nothing for the others. An older prekey's half should be worked out on the worker, not on the UI isolate. In Rust both steps together take about 0.12 ms. And `_rowFitting` can return the size it measured.

**Where speed is not a reason:** the relay's frames, the ledger, presence, the local network's beacons, checks of home records, moves and vouches, the direct network (already Rust), probing the relays (already on its own isolate), relay choice, groups and hosting settings. These move so there is one copy, or not at all.

`Buddies.isBlockedAddress` and `Buddies.byAddress` each go through the whole list every time (`lib/friends/buddies.dart:379`, `:624`). The TL;DR and followed topics ask the first once per message, and followed topics the second as well. A map by username for both mends it.

## What moves into the core

The units are in the order they should go. All of them take the clock, timers and random bytes from outside, so that tests can set them. Every kept file and every byte on the wire stays as it is unless a unit says otherwise.

### 1. Rules and signed records

The safety number, add links, file cards, wallet words (`lib/friends`), a hosted relay's address (`lib/relay_host/address.dart`), home records and move statements (`lib/net`). They become `now` calls, which a browser page can ask synchronously too, so no caller changes shape. Checking them needs nothing from the host. Making a home record or a move statement needs the account's signature, so the core gives out the bytes to sign and takes the signature back; that part stays asynchronous. The signed bytes stay exact (`lib/net/home_record.dart:80`, `lib/net/move_statement.dart:44`), as do the safety number's 5,200 rounds.

### 2. One native library

`native/p2p` is a second Rust library with its own loader, its own memory rules and its own command layout. This unit builds it as a crate of the core, so an app carries one library with one contract number. The Dart binders for Tor and the VPN go first (366 lines).

Then a choice for the owner. Every system with a VPN today uses the core's, which carries the app's own traffic only. The iPhone has none yet: its system tunnel is in the project but left out of the app (`UPLINK_VPN_SIGNED` is `NO` in `ios/Runner.xcodeproj`). If the iPhone does too, WireGuardKit (2,809 lines), the extension and its channel can go: 3,368 lines and a Go build. The risk is the iPhone build, which has never carried this library.

### 3. Relay choice

Which relays there are, how far each is, which to use, and what a typed address means. Interface: `watch(all | in use | none)`, `check(address)`, `tidy(text)`, `whois(address, name)`, `set_auto(bool)`, and an event with the rows. It must know whether a call is on, whether the app is in sight, and which relays a circle has granted.

To keep: a move only for a gain larger than both 25 ms and a quarter of the present time, never in a call, never away from the person's own relay. A `ghost-relay://` address is checked over Direct, and the relay must prove its name (`lib/net/relay_choice.dart:151`).

### 4. Packets and the switchboard

The switchboard picks a packet's routes, seals it, waits for an answer, tries the next, joins pieces, and drops repeats. Interface: `send(to, kind, body, how)`, `send_mine`, `send_every_way`, `handled(seq)`; events `Packet`, `Acked`, `Stranger`, `Route`.

Two things make it possible to move in steps. **A register of kinds:** today `Net.listen` gives every packet to every listener (`lib/net/net.dart:1800`, 12 callers). In the core each kind belongs to the core or to the host. All start with the host and move one at a time; an unknown kind goes to the host. **An early buffer:** Friends keeps up to 400 packets that come before it is ready (`lib/friends/friends.dart:2520`); that buffer moves into the register.

What must stay exactly:

- the order a packet is taken in (`lib/net/switchboard.dart:823` to `:954`), including that a repeat is answered again and then dropped;
- an answer goes back only by the route and link it came by;
- packets and envelopes byte for byte (`packages/uplink_crypto/lib/packet.dart:57`, `:124`), and at most 60 KB on any route;
- dates taken from 31 days back to 1 ahead, seen ids kept 40 days, prekeys 38, against the relays' 30;
- a day of the seen list written before the tail is emptied (`packages/uplink_crypto/lib/seen.dart:218`);
- 4 seconds for an answer, a call's ring not sent again after 35, a prekey asked for at most every 10 minutes.

It needs forward secrecy and sealing from the encryption chapter. Ship it with unit 5: alone, each packet would cross between Dart and Rust once more than now.

### 5. The relay connection and the dialler

Hello, signature, rooms, presence, frames, reconnecting. The dialler is part of it because a connection must never go straight out when a person has chosen Tor or a hop. Interface: `connect(url, signer)` answering a connection with `join`, `leave`, `look`, `keep`, `send_room`, `react`, `ask_directory(json)`; `set_way(off | hop | tor)`; `Relay::hello(url)` for a look without signing in; `proxy_port()` for Dart code that still makes requests. Room packets cross as raw bytes, never as JSON.

It must make several at once: the app's own (`lib/net/net.dart:618`), and one more each for a move to another relay, the agents' voices, a paired computer and managing a hosted relay.

From the host it needs a signature (on Android the key stays in the system's key store), network changes, whether the app is away, and the push token.

What must stay: frame kinds 1, 2, 3, 4, 8, 9 and 11 up and 1, 2, 4, 7 and 10 down; the home record said before the route counts as up; reconnecting after 3 seconds, doubling to 30, spread by a tenth, with codes 4012 and 4409 treated as now (`lib/net/hub_carrier.dart:621` to `:654`). A room's place moves on only once what came was handled. A relay keeps one connection per device name, so the change from the Dart client to the core's is one flag read at start, never both at once.

About 1,000 lines cannot go at once: the proxy and the code that closes abandoned dials (`lib/net/tunnel/give_up.dart`) stay as long as any Dart `HttpClient` does.

### 6. Own room and homes

The room an account's devices share, where the account lives, moving it, and the fallback to a circle's relay. Interface: `move_to(relay)`, `whois(name)`, `hear(record)`, a mirror of the home, and one question to the person, `MoveToCircleRelay`, answered yes or no. Home records last 30 days and are remade every 10. A move signs in at the new relay before it tells the old one or any friend (`lib/net/homes.dart:396` to `:503`). The fallback's 10-second tick also drives another watcher on computers (`lib/desktop/main.dart:393`), which needs a tick of its own first.

### 7. Local network and LoRa

Interface: `set_lan(bool)`, `set_lora(none | tcp | serial | usb)`, `links()`. Two things stay with Android: the USB radio (`LoraUsb.kt`, 213 lines) and the multicast lock (`LanEar.kt`, 49). To keep: port 16963, the beacon's sizes and its marks, which stay the same for ten minutes; 200 bytes by 6 parts for LoRa.

### 8. Direct and the ledger

Half of Direct is Rust already (iroh, `native/p2p/src/node.rs`). The other half is 3,995 lines of Dart that decide whom to dial, keep the cards, and drive it through commands laid out by hand on both sides. The ledger (1,314 lines and its files) notes what was handed to whom. Moving the first removes the binding between them, about 1,200 lines of Rust by a reader's estimate.

Interface: `set_direct(on, helpers_only)`, `network_changed()`, `away(bool)`, `open_stream(node, channel)`; events `DirectChanged`, `HolderAsk`. To keep: the card's text and its 30 days, the three channel numbers, the node key as kept (it belongs to the account), and that a node is stopped, not freed.

### 9. People

Friends by username, blocks, vouches, introductions, their devices, and the watch on names. Interface: `add`, `accept`, `decline`, `remove`, `block`, `vouch`, `share_profile`, `lookup(name)`, the introduction calls, one event `people_changed(ids)`, and mirrors by id and by name.

This is where the kept state should change: one row for each friend, with pictures as files, in place of one JSON list. On Android `Buddies.kt` keeps today's list and makes the routes' peers from it, and `Groups.kt` and `HubPeek.kt` read it from there. All three, and the calls in `MainActivity.kt` (`:502` to `:507`), move in the same step. `lib/me/cosmetics.dart` imports Flutter's `Color` and has to be split first.

To keep: a block or a removal wins over any older list or backup, a goodbye is sent before the friend is removed, a request counts as accepted only when the directory agrees, and the signed text of vouches (`ghost-vouch v1`).

### 10. Friend messages and groups

Messages to a friend, resending, receipts, notes to self, files' cards, and groups. Interface: `send_text(to, words)`, `typing(to, on)`, and for groups `create`, `rename`, `add`, `remove`, `set_admin`, `leave`, `send`; events `message(row)` and `message_state(id, state)`. In the core the row, the seen note and the outbox belong in one database transaction, so this unit waits for the message store.

To keep: one id and one time for the envelope, the row and the copy to one's own devices; resending after 20 seconds, doubling to 300, hourly while the relay holds it, failed after 3 days; thread ids as they were made, never computed again (`lib/standalone/chats.dart:333` uses Dart's `hashCode`); groups of at most 50, changed only by an admin with a higher version.

`Groups.kt` (347 lines) stays while group rows on Android are the system's MMS rows.

### 11. Own-device sync

1,500 lines in the middle of `lib/friends/friends.dart` (783 to 2282) that bring a returning device level: messages, read marks, removals. It has the most rules in the least space, so it comes after its neighbours have settled. Interface: `catch_up()`, `note_read(chat, at)`, and a mirror saying how far it has got.

To keep: a round is not cut in the middle of one moment, unless that moment alone fills a round (`lib/friends/friends.dart:2222`), the end counts the parts, a copy is passed on once, a read mark only goes forward, and the limits (3,600 rows, 480 KB, 64 parts a round, 40 rounds).

### 12. VPN client and rewards

Interface: `nodes`, `choose`, `turn_on`, `turn_off`, `buy`, `usage`, and an event `VpnChanged`. Turning on must answer at once and report by event, which cures its row in the table above. It needs the wallet's signature from the money chapter.

### 13. Hosting and managing relays

The relay itself is Dart (`services/relay`, 42,810 lines and 34,338 of tests) and runs inside the app, on the UI isolate. **It should not be rewritten in Rust now.** It serves every official relay and is the best test the core's client will have. What should change is where it runs: as its own program, which Uplink Relay already is, started and steered by the core. That takes hosting off the UI isolate and 32,089 lines of relay code out of what the app links. The program still lacks the local network door, Direct, public sharing, the network check and a local control channel.

Interface: `host_set_on`, `set_limits`, `set_options`, `set_pass`, `choose_circle`, `use_here`, relay pairing, and one `HostView` in place of about 45 members.

To keep: the folder's files, which older builds and Uplink Relay read; `run.lock` held before the folder is opened and let go after the hub has stopped; the hand-over file kept until the other side has saved; no listening on mobile data; one hop only, with grants asked before a dial, after it and every 5 seconds. The lock needs care: Dart's file lock is `fcntl` and Rust's usual one is `flock`, and on Linux the two do not see each other. The core must take the same kind, and only one side of the app may open the file.

About 580 of these lines stay in Dart, as Uplink Relay uses them.

### 14. Start and settings of the network

`lib/net/net.dart` starts all the rest, in order, and is what the screens ask. When the units above are in, the rest of it moves too: `start(config)`, `stop`, `set_away`, `network_changed`, `set_relay`, `set_route`, `want(who, yes)`, and one `NetState` mirror. `Net.instance` stands on 324 lines of `lib`, 106 of them in `lib/ui`, so a thin Dart face of about 500 lines stays. A change of the mirror must not count as news in itself: Friends sends again at each change of Net (`lib/net/net.dart:386`). The relay's address, `net_hub`, is read by `HubPeek.kt` while the app is closed, so both move at once.

## What stays in Flutter or with the system

| What | Why |
|---|---|
| A thin `Net` face, about 500 lines | The screens go on working; it holds a copy of the state, no logic |
| Words and translations | `lib/ui/network/hide_from_relay.dart:36` recognises problems by their English sentence, so the core must give codes first |
| The proxy, `lib/net/tunnel/give_up.dart`, `TunnelHttpOverrides` | Until no Dart code makes a web request |
| Android SMS, USB radio, multicast lock, reachability, key-store signing | Only the system gives these |
| The browser's WebSocket, timers and storage | The page owns them |
| `lib/friends/people.dart` (313), `lib/friends/pending_add_link.dart` (74), `lib/net/required_version.dart` (49) | Start order, links opened from outside, updates |
| The safety number's sheet, QR codes, hosting screens | Display |

## Said more than once

| What | Copies | Where they differ, and which is right |
|---|---|---|
| Relay sign-in and frames | `lib/net/hub_carrier.dart`, `HubPeek.kt`, and the SDK in Rust, TypeScript, Go and Dart | The app's is right: only it reconnects, replays rooms and keeps receipts. The SDK's are in another repository, so this move deletes none; its Rust one (659 lines) is a useful start |
| Pair keys and sealing | `packages/uplink_crypto/lib/crypto.dart`, `E2eCrypto.kt`, `Net.kt`, the core's `native/core/src/keys.rs`, the SDK | Alike; the core's becomes the one |
| Home records and moves | `lib/net` and `services/relay/lib` | Alike, held by shared vectors. The relay's copy stays |
| Limits of a hosted relay | `lib/relay_host/limits.dart`, `services/relay/lib/host_limits.dart` | The app's has two things more (`storagePay`, a preset) |
| How the disk is divided | Offers use the whole disk by weight, the piece store uses the Files part, public sharing takes 35% where there are no weights (`lib/relay_host/public_share.dart:47`) | Three answers to one question. The owner has to pick one |
| The list of official relays | `lib/net/official_relays.dart` has twenty, `services/relay/lib/settings_file.dart:13` ten and two old names | The app's is right |
| Merging two friends lists | `lib/desktop/own_calls.dart:175`, `lib/friends/buddies.dart:485` and `takeFromAccount` | Three sets of rules, named together at `lib/friends/buddies.dart:427`. One function should answer |
| WireGuard | boringtun, WireGuardKit, Android's library | boringtun, in the core |
| Starting the network | `startOwnFriends` and `startPeople` (`lib/friends/people.dart:50`, `:157`) | Nearly the same list twice; one list would do |

Some look like copies and are not. "Is this address local" is asked with three meanings: may Direct dial it (`lib/net/p2p/p2p.dart:1039`), does it go around the tunnel (`lib/net/tunnel/tunnel.dart:406`), is it on a home network (`packages/uplink_routes/lib/lan/lan_wire.dart:96`). The proofs on Direct and local links differ on the wire. The core needs each under its own name.

## Can go today

Each was searched for in the app, its tests and the platform code.

| What | Lines | Why it is safe |
|---|--:|---|
| Android's system VPN: `VpnTunnel.kt`, its manifest entries, dependency and registration | about 276 | `VpnTunnel.forHere` (`lib/vpn/tunnel.dart:48`) uses the core's tunnel on Android; only the iPhone uses the channel |
| The Mac's system VPN: `VpnChannel.swift`, `macos/UplinkVpn`, two entitlement files, two Xcode targets, a branch of the release script | 708 and the project entries | Goes into the app only with `UPLINK_VPN_SIGNED`, which is `NO`. The tunnel is still built each time, Go part included, and `VpnChannel.swift` is still registered at start (`macos/Runner/MainFlutterWindow.swift:187`), so that line goes too. The Mac uses the core's tunnel |
| `ManageLink`, `ManageOverLink` (`lib/relay_host/manage.dart:453`) | 29 | No user here; the separate relay app names one in a field it never uses |
| `Sms.groupOf`, `Sms.groupForget`, their two channel cases, `Groups.forget` | about 8 | Nobody calls them. `Groups.ofThread` stays |
| `MoveStatement.same` and `_eq` | about 11 | No caller |
| `HubCarrier.storage`, `Homes.movedElsewhere` | about 8 | Written, never read |
| `RelayHandover.mayRun` | 5 | One test asks it |
| `askRelay` (`lib/net/official_relays_io.dart:30` and its web twin) | 2 | A comment mentions it |
| `PartJoiner.add` | 8 | Eight test lines in three files, two of them in `packages/uplink_crypto/test`; they can use `join` and `opened` |
| `FakeVpnTunnel`, `MemoryVpnVault`, four Meshtastic helpers | about 100 | Used by tests alone; they move to the tests |
| The extra copy for devices that never said which they are (`packages/uplink_crypto/lib/forward_secrecy.dart:154`) | a few | Ended by its own date, 20 December 2026. Four tests set that date |

`circleState` always answers `chosen` in the app (`lib/relay_host/relay_host_io.dart:1552`); the screens' tests use the other answers, so it goes with unit 13.

## In a browser

A browser has one route, the relay. Units 2, 7, 8, 12 and 13 are left out of that build, and groups with them. The rest moves.

The core already runs in the page for short calls and in a worker for longer ones. The connection belongs in the worker: it can hold the WebSocket, open what the relay kept, and hand finished rows to the page, which takes the encryption off the thread that draws. The worker only answers requests today. It needs events, timers and storage first.

## How it would be tested

There are 32 files and 384 tests in `test/friends`; 49 files and 19,442 lines in `test/net`; 18 files and 3,150 lines in `test/relay_host`; 1,259 lines in the routes package; 111 Rust tests in `native/p2p`. 72 test files use the relay's own package, and 43 of them start its hub or the whole relay in the test (counted by `Hub(` and `Relay(`). Those are the best test of a Rust client, so it stays a test dependency.

Shared vectors exist for home records (`test/home_record_vectors.json`), moves (`test/vectors/move_v1.json`) and ML-KEM. **There are none for packets, pieces, envelopes or the forward-secret layout.** Write those from the Dart code before a line of unit 4. Existing tests already hold values for cards, link proofs, beacons, address rules, safety numbers, vouches, limits and management requests; they only have to be written out as files.

For units 4, 5 and 11, run both versions against one relay with a scripted clock and compare what is sent and kept. Friends and Buddies call `DateTime.now()` and `Timer` directly, so give them a clock first, in Dart. `test/live` then runs an old and a new app against each other on the real relays.

## Not looked at

- Every "worked out" above is arithmetic on a Mac's figures.
- `lib/net/name_watch.dart` and the first third of `lib/net/ledger.dart` were read by one reader only. `native/p2p/src/node.rs`, `native/p2p/src/wire.rs` and most of `native/p2p/src/tor.rs` were searched, not read through.
- The SDK's copies were compared by outline only. The separate relay app was known only from this repository's history.
- Whether the compiler already leaves out relay code the app never uses was not measured.
- Whether files ever go over the local network route was not settled.
