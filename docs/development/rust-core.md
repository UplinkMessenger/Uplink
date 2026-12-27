# One Rust core under every screen

What Uplink knows and does is moving out of Dart into one Rust library, so that Flutter only draws and animates. This page says where that library is and how far the move has come. [The plan](rust-core-plan.md) says where it is going and in what order, [the audit](../reports/rust-core-audit/README.md) what was found in the code before it began, and [Taking a part](rust-core-handoff.md) who has what is left and how a part is moved.

Before a release, run `python3 tool/compatibility/run.py` from a clone with the `v0.16.6` tag to compare headless devices against a pair running that release on a temporary loopback relay.

## Why

- **Speed.** Work that holds up the screen, or keeps a computer's processor busy, leaves Dart.
- **More than one face.** A command line, a native Mac app or a widget could sit on the same core, because nothing in the core knows Flutter is there.
- **Less code.** Today the same thing is often written two to four times: in Dart, in Rust, in Kotlin or Swift, and again for the browser. Each move ends with the old copies deleted.

## Where it is

Recap prompts, lookup keys, unread conversations, map excerpts and weekly batches now come from the core. The app supplies the model, language and translated attachment names. Reading across all chats still depends on the chat list.
Work links now have [shared address and card examples](../../test/work/work_link_test.dart) for all seven services, plus [account and request examples](../../test/work/work_reads_test.dart). The app asks the core to choose accounts, decide refreshes and retries, and shape copied posts, service status, GitHub previews and Notion boards. Dart does vault and network I/O and supplies the localized labels. The examples await replay.
The core chooses which game or song to announce, merges notes and schedules their delivery, and handles the usage queue and custom look codes. The app provides the device readings, timers, storage, network and drawing. [Shared examples](../../test/small_rules_test.dart) and the offline queue recording await replay.
The core schedules sign-in approval, computer codes and connection checks together. The app sets one timer for the next deadline and carries out the requested device and network actions.

Connect and Settings ask the core which networks and actions to show. For sign-in, the core chooses the available methods, steps, pairing actions and embedded page settings. Flutter supplies the fields and localized words, opens the browser and other apps, and handles the platform views and HTTP requests.
For file playback the core parses ranges, restores the partial index, schedules relay reads and decides which reads a seek cancels. [file_stream.dart](../../lib/files/file_stream.dart) serves the player on loopback, holds the open files and subscriptions, and acknowledges each write after the bytes and index are on disk.
The recording mix, stereo clock correction and the call's recent captions have rules in the core. The app will switch after the call engine lands.

The core is [a repository of its own](https://github.com/UplinkMessenger/core), pinned here at `native/core` as [the other parts](repos.md#parts-pinned-from-their-own-repositories) are. It holds the crate, the Dart package that asks it and the worker a browser runs it in. Its README says how it works and how to add to it. In the app it is one library, `uplink_core`, which Flutter builds whenever it builds the app or runs a test. There is no second implementation in Dart to fall back on.

| Here | What it does |
| --- | --- |
| [app_core.dart](../../lib/app_core.dart) | Opens the core that runs, keeps what it says with the app's choices, and sends what it asks to be sent |
| [Core.kt](../../android/app/src/main/kotlin/com/infamousvague/ghostmessaging/Core.kt) | Asks the core from Kotlin, for what Android does with no Flutter running |
| [tool/perf/core_bench.dart](../../tool/perf/core_bench.dart) | Times every kind of call as the app makes it, over made-up data the size of a busy account's |

After a change to it run `make core`. Building for another processor or system needs its target once, from `native/core`: `rustup target add aarch64-linux-android`, for example. The build says which one is missing. For a browser, `node native/core/web/build.mjs web` puts it beside the page. [build-web.mjs](../../tool/build/build-web.mjs) does that by itself.

Uplink Admin has to do [three things](https://github.com/UplinkMessenger/core#in-a-browser) as soon as it takes this package.

## Where things stood

Counted on main at `b8ed1e536` (0.16.6), before any of this.

| | |
| --- | ---: |
| Dart in `lib/` | 1,038 files, 379,406 lines |
| Of it, outside `lib/ui/` | 637 files, 204,168 lines |
| Of that, files that import no widgets and could run without a screen | 538 files, 163,255 lines |
| Files that can all reach one another through imports | 670 files, 294,395 lines |
| Global objects reached as `X.instance` | 124, used 4,668 times |

Rust was already in the app, as separate pieces that shared nothing:

| Crate | What it did | How Dart called it | Now |
| --- | --- | --- | --- |
| `native/uplink_compute` | Search, history pages, pictures, file sealing, recordings | 26 `@Native` functions with hand-packed buffers, each beside a second implementation in Dart | In the core |
| `native/uplink-update` | Which parts of an update are already here | `DynamicLibrary.open`, and JNI on Android, beside a Dart and a Kotlin implementation | In the core |
| `native/p2p` | Direct links, Tor, the VPN, post-quantum keys | `DynamicLibrary.open` and a C header | As it was |
| `native/voicefx/deepfilter` | Noise removal | Through C, linked into `voicefx` | As it was |

A fifth, `uplink-core`, is in the [SDK's repository](https://github.com/UplinkMessenger/sdk). It speaks the relay's protocol for spaces and is what the SDK's other languages are held to. The app does not use it: it has its own Dart for the same packets.

## How far this is

| Step | State |
| --- | --- |
| Read every part of the app and list what should move, with what it costs today | Done: [the audit](../reports/rust-core-audit/README.md) |
| Time the heaviest paths in Dart and in Rust | Done on a Mac. A middling Android phone, an iPhone and Chrome are still to do |
| Design the core, have the design attacked, and mend it | Done: [the plan](rust-core-plan.md) |
| One library with one door, in place of two libraries with a Dart copy each | Done |
| Keys and seals | Done |
| Delete what the audit found that nobody uses | Done where nothing of the app's hangs on it. Each chapter of the audit lists what is left |
| What a text from a stranger is: sign-in codes, kinds, spam, scams, and which texts Android makes no notification for | Done: the first of the rules |
| A repository of the core's own | Done |
| A core that keeps running, remembers and speaks first | Done, with the order of the rail and its sync as the first to live in it |
| The database, with friends' messages as the first to live in it | Done |
| The rules of the network, spaces and circles | Done, with what moderates a space by itself. Each was held to recordings of what the Dart answered |
| The app switched to them: people, that is friends by username, their requests, blocks, vouches, introductions, new devices and the watch on usernames | Done. `Buddies` only shows what the core says |
| The same for how friends' messages travel: sending again, receipts, read marks, the account's own devices catching up, and groups | Done. `Friends` and `Groups` only show what the core says |
| The same for circles, that is what a circle is, who is in it and may do what, its room, its keys, its relays and its invite words | Done. `Circles` only shows what the core says |
| The same for one open chat: the rows its messages make, sending again, and what waits for later | Done. `OpenChat`, `Scheduled` and `Snoozed` only show what the core says |
| The same for the network: links to relays, which way a packet goes, where an account lives, its own room, who goes on under new keys, and which relay is used | Done. Dart handles socket operations and signing |
| The same for what an account's devices keep the same: the shared record, drafts and the other things that are carried for whoever asks for it, which plugins are on, and the sign-ins to other networks | Done. The Dart reads and writes the parts that are still its own, such as settings, as it is asked |
| The same for a space's chat: its messages, edits, votes, reactions and tips, who may do what there, its rules, and what someone who was away is handed | Done. `HangoutRoom` shows what the core says, and carries packets, keys and signatures between it and the relay |
| Reports, feedback, export and the local API | Rust handles the version 1 protocol and sealed sessions, report and feedback forms, and export formatting. Dart connects devices and the app's services. |
| Payment screens, gifts and the shop | The core checks displayed terms before payment, keeps gift receipts and retry IDs, and decides which items and upgrades are available. |
| Circle pages, people across rooms and Files, reviewed roles, invitations and blends | The core keeps `circles_blends` and sends changes to both member lists. Check old records, grants, key changes and mixed versions in the final round. |
| Personal spaces, live chat and polls | The core keeps memberships, folders, read marks and audio choices. It prepares gatherings, invitations, polls, text messages and moderation decisions for the app. |
| Direct connections, delivery records and network startup | The core chooses when to start routes, verifies device cards, runs direct links and compares a week of deliveries. Dart connects the existing native transport and keeps files on the device. |
| How HTTP connections go out, relay rewards and the VPN | The core chooses direct, a hop, Tor or the VPN and manages leases, data and packs. Dart connects sockets and supplies the vault and tunnel. |
| Nearby devices and radio | The core discovers LAN peers and runs the links and Meshtastic protocol. Dart supplies sockets, USB and serial links using the existing routes package. |
| The same for search: messages in all chats, people, settings and emoji, what a search is narrowed to, and the searches a person saved | Done. `Searches` only shows what the core says, and the app hands over the messages that the core does not have, of other apps and of the phone |
| Signing in, approving a device, starting over and keeping invites | The core chooses the next step. The app asks the relay and uses the device's key store and files. |
| Money, passes, the lock, the vault and agents | The core runs the wallet and vault, checks the lock and keeps the grants. The host signs and handles storage and connections. |
| Chats of linked accounts | The core keeps messages, talks to the helpers and feeds changes to the app. Search reads the same history. |
| Delivery between friends and the network | Messages, receipts, device handovers and the rail travel inside the core. The app provides the device links. |
| Opening what an older version kept | The core checks disk space and keeps the older copy readable when moving chats. |
| The list of all chats | The core orders and groups the rows, counts unread messages and handles marking chats read. |
| Linked accounts and helper programs | The core handles switches, service features, workspace choices, shared lists and the checks before a helper starts. |
| The parts reaching each other inside the core, without a word through Dart | Begun: who goes on under new keys, and where accounts live |
| Files, folder sync and Drop | The app asks the core for the list, transfers, folder changes and nearby exchanges. Dart carries requests, reads and writes files, and draws the result. Playing a file as it comes down and the screens are separate parts. |
| Plugin packs and the marketplace | Ready for testing. The core runs pack rules, tracks installs and checks the catalog. Dart provides files, networking and drawing. |
| Copying a Discord server | The app uses the core for channel and role mapping, the copy, the report and the archive. Dart connects the Discord helper, circle and file store. The [layout examples](../../test/discord_clone/layout_contract_test.dart), archive examples and end-to-end tests await a run |
| The phone link, and the phone's texts on a computer | The core plans pairing, phone requests, key changes and desktop message rows. Dart and Android connect devices and keep secrets. |
| Plugins and the marketplace on screen | The core orders shelves and checks switches, permissions and updates. Dart shows each shelf and asks for consent. |
| Submitting and reviewing plugins, and the authors' kit | The core checks drafts, prepares submissions and compares review copies. The author command shares its checker. Dart reads files and presents the form and results. The public kit keeps its own API. |
| Files on screen | The core orders files, chooses actions by access, gives transfers and Drop their next step and sets cache limits. Dart reads and writes files and draws the result. |
| The assistant on screen, models and pictures | The core chooses the model, plans downloads and retries, orders tasks and checks picture service grants. Dart runs inference, fetches files and displays progress. |
| The assistant in a circle, and its browser | The core chooses the answering device, counts questions, splits replies and prepares browser input, tool lists and Notion requests. Dart holds credentials, starts programs and drives the browser socket. |
| The TL;DR page, widgets, followed topics | The core chooses the sections, topics, entries and filters on the page and prepares the launcher snapshot. Dart and Android draw the widgets. |
| Work links and the Discord copy on screen | The core chooses a reader, arranges link cards, groups posts and plans the channels and dates for a copy. Dart draws the pages and keeps tokens in the host vault. |
| Slack and Discord workspaces | The core orders channels, checks access and tracks collections, saved sources and plugin grants. Dart draws the workspace and shows menus. |
| Google Messages | The core reads Google Messages data and matches threads, messages and business names. Dart and Android pass messages between the core, the browser and the device. |
| What plugins make of a message | The core classifies messages, offers actions and replies, remembers translations and tracks confirmed cleanup. Dart connects platform services and presents choices. |
| Themes, keys, a computer's files, usage, the log | The core chooses saved looks, checks shortcut conflicts and sound choices, plans preference files and calculates usage and performance readings. Dart applies the look, writes files, plays audio and samples the device. |
| The phone's own texts | The core combines conversations, prepares picture messages, handles key records and decides retries. Android reads the phone's message store and sends the messages. |
| All that is left, from the account and calls to what the screens still work out | Being done, a part at a time: [who has what](rust-core-handoff.md#who-has-what) |
| Me, profiles and linked numbers | Rust keeps the profile and account links, reconciles devices, handles username and number requests, batches badge checks and decides which pieces the account can wear. Dart draws the result and connects the phone, browser and network. |
| Finding, inviting and blocking people | Rust writes the friends list, matches contacts and plans requests, including when payment is offered. It chooses who receives each invitation and checks pending copies. Dart shows confirmation, sends texts and opens the share sheet. |
| The composer and message menu in texts, friends' chats, linked chats and spaces | The app reads the core's buttons, banners, message actions and formatting. The core plans sends and draft recovery, handles mentions and typing, remembers map choices and writes exports. Screen tests remain for the last round. |
| Starting the app and opening links and notices | The core orders startup, recognizes a restored installation, decides what a linked computer takes from a phone, and resolves pending invitations and notification targets. The host opens stores, asks the system for access and shows the requested page. |
| Settings and kept choices | Ready for testing. Rust reads the existing records and overlays, keeps settings in the database and decides which choices to share and which pages to show. Dart keeps the immediate screen copy and writes the old files for earlier apps. |
| Account and lock on screen | Ready for testing. Rust drives sign-in and code handover and decides when to prompt, lock or reveal a vault item. Dart draws the pages, carries sealed room traffic and asks the device for authentication. |
| Notifications, held messages, threads and list actions | The core chooses what to show and when, checks new chats, groups replies into threads and chooses the available commands. Dart and Android supply contacts, post notifications and open the selected conversation. |
| The rules of what comes after them: calls, the record an account's devices share, other apps' chats and signing in to them, the list of chats, search, the app's lock, the vault, agents, money, summaries and topics, the assistant, plugin packs, the account itself, and the programs that speak to Signal, WhatsApp, Matrix and Telegram | Done, each held to recordings of the Dart. The app doesn't ask for them yet |
