# Taking a part of the move to Rust

**The goal: all of Uplink's logic in one Rust core.** Dart only draws, animates and links the core to the device. Then a new UI, in Swift or in a terminal, can be built on the core without writing Uplink again.

This page is for a coding agent, or a person, who takes a part of that work. [How far it is](rust-core.md) and [the plan](rust-core-plan.md) have pages of their own. Where the plan leaves something in Dart because moving it gains little, this page goes before it.

**To begin:** find your part under [Who has what](#who-has-what), set up as in [Starting](#starting), read what it lists, and go through [How a part is moved](#how-a-part-is-moved) from its first step.

- [What is logic](#what-is-logic)
- [The goal line](#the-goal-line)
- [Who has what](#who-has-what)
- [Starting](#starting)
- [How a part is moved](#how-a-part-is-moved)
- [What must not break](#what-must-not-break)
- [Checks](#checks)
- [Notes on the parts in hand](#notes-on-the-parts-in-hand)
- [Handing back](#handing-back)
- [A prompt to begin with](#a-prompt-to-begin-with)

## What is logic

Ask of every piece: **would someone writing a UI in Swift have to write this again?** If so it goes into the core, also where the Dart gets no shorter by it.

| In the core | In Dart |
| --- | --- |
| What is shown, in which order, and since when | Drawing, layout, colours, animation |
| What may be done, and why not | Focus, scrolling, dragging, menus opening, going back and forward |
| What a press does, and what comes next | What fits in the window |
| What is kept, sent, counted and tried again | The words in 28 languages, and the sentence for each code the core gives |
| Which program is started, when, and what its answer means | Links to the device: sockets, files, key store, timers, notifications, camera, microphone, WebRTC, players, pickers, starting a program |

- Dart may ask how wide the window is and what was pressed. It may not work out "may they?", "how many?", "in which order?" or "what now?".
- What runs for every frame, such as a sound level or a place on a floor, stays in Dart. The core gives the rule or the table for it once.
- A Dart class that only hands on goes too. One that stays draws, links to the device, or holds what a screen has to read at once.

## The goal line

A command line program, `uplink`, which Claude will write in `native/core/cli`. It is made of the core, a WebSocket library and nothing else of Uplink.

```text
uplink make NAME            makes an account
uplink in NAME              signs in, and says which code to compare
uplink chats                the list, with unread counts
uplink read CHAT            the newest messages
uplink send NAME WORDS      sends, and says when it arrived
uplink listen               prints what comes
```

In the core's CI, with a relay on 127.0.0.1, it has to do this:

1. Two copies, each in a folder of its own, make an account each and add each other as friends.
2. One sends. The other lists its chats, sees one unread and reads it. The first sees that it arrived.
3. The second is stopped while three more are sent. Started again, it has all four, once and in order.
4. A third folder signs in to the first account, is let in by the first, and gets the conversation.

**It passes only if the program holds no rule.** Every question of the core that it answers is about a socket, a file, a key, the time or a line in the terminal. Any other ends the run and is named. The program stays under 800 lines.

It can begin once parts 5, 7 and 18 below are in. From then on each part adds its page (`circles`, `files`, `call`, `settings`), and **a part is done when this program can show it**.

## Who has what

**Since the evening of 26 December 2026 all of the building is Codex's, in several chats at once.** Claude writes the status on [the one pull request](https://github.com/UplinkMessenger/Uplink/pull/2115) and does the last round of reviews and mending. Where this section differs from the rest of the page, this section holds.

1. **Write first, switch after, test at the end.** The core's side of every part is written at once: rules, engine, calls, and unit tests for what could be got wrong. That needs none of the parts under "after", since the app doesn't change. Then the app is switched to them, in the order of "after". Then one round of all tests and reviews goes over everything.
2. **One pull request for the app: 2115.** App changes go straight onto `claude/rust-core`. Open no other pull request there.
3. **Core changes go straight onto the core's `main`** wherever they compile. What doesn't compile yet waits on a branch of its own.
4. **Parts come in by turns.** Each push used to make every other chat rebase and check again. So: `/private/tmp/uplink-seed/land "Core N" COMMAND`, where COMMAND is one script for the whole landing: fetch and rebase both clones, write `core.g.dart` anew (never merge it by hand), `cargo check --all-targets`, `dart analyze lib test` and `dart analyze native/core/dart` (the app's analysis never looks in there), push the core, move the pin of `native/core` in the commit that uses it, push the app. Push without force; the pin only goes forward. As many finished parts in one turn as there are. If something fails, let the script end, mend it outside, take another turn. Core 2 goes first by itself, since the others wait for its parts. Nobody pushes outside a turn. A core change that asks the app for a new answer comes in with that answer or with a default. While writing, stay on the base you have, and check only the files you changed.
5. **Until the last round, run only** the unit tests of the module you touched. No whole test folders, no release build, no clippy, no timing, no breaking of rules on purpose, no second review. `flutter test` builds the whole core with link-time optimisation and takes minutes each time, so leave it for the last round.
6. **As many helpers at once as the chat allows,** one part each, each in a clone of its own. Writing doesn't wait for a build. All chats share one computer, so put `/private/tmp/uplink-seed/build` before each heavy command, from `native/core` or the app's root: it takes the first free of six places, and gives a new clone the libraries already compiled, so that `cargo check --all-targets` takes 40 seconds and not many minutes. Set no other `CARGO_PROFILE` values. A clone's `target` takes 1 to 3 GB: delete the clone when its part is in.
7. **A part is ready** when 4 is true. Say so in your chat: READY, the two commits, and TO TEST with what was not checked, the dangerous first (what 0.16.6 kept, two devices with an old and a new version, money, keys). Bring its row below up to date.
8. A fault in security or privacy that today's app has is never named in a commit, a comment, a test or a pull request. Tell the owner in the chat.
9. `main` of the app stays closed. Nothing is released or deployed.

| Chat | Parts, in this order |
| --- | --- |
| **Core** | 1, 3, 11 to 17, then 37, 42, 43, 44 |
| **Core 2** | 5, 6, 7, 8, 9 and the update's fixes, then 10 and 21 |
| **Core 3** | 18, 19, 20, 22, 23, 24, 25 |
| **Core 4** | 26, 27, 28, 29, 30, 31, 32 |
| **Core 5** | 33, 34, 35, 36, 38, 39, 40, 41, 45, 46, 47, 48, 49 |

No file belongs to two chats at the same time. Where a caller of yours lies in another's file, change that line and nothing around it. A chat that is done takes the next part nobody has begun, from the chat with the most left.

### In hand

Half finished or further, with their branches. Those of parts 5 to 9 were begun by Claude, and nobody works on them now: Core 2 takes them over whole.

- They were written beside each other, so they meet in `running.rs`, `lib.rs`, `app_core.dart` and a few more. Bring them in one at a time, in this order: 9, 7, 6, 8, 5, then the update's fixes.
- Parts 6 and 7 both have a question named `relay_ask`, with other arguments. Call the one of part 6 `web_ask`.

| | Part | In the app | In the core | Who | After | State |
| ---: | --- | --- | --- | --- | --- | --- |
| 1 | Plugin packs and the marketplace | `lib/plugins/pack`, `lib/market` | `packs` | Core | | **In the branch** |
| 2 | Files, folder sync and Drop | `lib/files`, `lib/drop` | `shared_files` | Codex | | **In the branch** |
| 3 | Calls | `lib/voice` | `talk` | Core | | **In the branch** |
| 4 | The assistant | `lib/claude`, `lib/mcp_images` | `assistant` | Codex | | **In the branch** |
| 5 | Sending from friends to the network inside the core | `lib/friends`, `lib/net` | `friends`, `people`, `net` | Core 2 | | **In the branch** |
| 6 | Money, then the app's lock, the vault and agents | `lib/wallet`, `lib/stardust`, `lib/app_lock`, `lib/vault`, `lib/agents` | `money`, `locks`, `agents` | Core 2 | | **In the branch** |
| 7 | The account, the profile and the record its devices share | `lib/account`, `lib/me`, `lib/invites` | `account`, `sign_ins` | Core 2 | | **In the branch** |
| 8 | Other apps' chats | `lib/inbox` | `linked`, `helpers` | Core 2 | | **In the branch** |
| 9 | Search and emoji | `lib/app`, `lib/emoji`, `lib/ui/command_palette` | `search` | Core 2 | | **In the branch** |
| 10 | The list of all chats | `lib/chat`, `lib/ui/chat` | `list` | Core 2 | 8, 9 | **In the branch** |
| 21 | Linked accounts and helper programs | `lib/inbox` | `linked`, `helpers`, `sign_ins` | Core 2 | 8, 10 | **In the branch** |
| 11 | Summaries, topics and the day | `lib/ai`, `lib/tldr`, `lib/topics` | `recaps` | Core | 10, for reading all chats | [core](https://github.com/UplinkMessenger/core/tree/codex/recaps), [app](https://github.com/UplinkMessenger/Uplink/tree/codex/core-recaps) |
| 11 | Summaries, topics and the day | `lib/ai`, `lib/tldr`, `lib/topics` | `recaps` | Core | 10, for reading all chats | **In the branch** |
| 12 | Work links | `lib/work`, `lib/github`, `lib/notion` | new `work` | Core | | [core](https://github.com/UplinkMessenger/core/tree/codex/work), [app](https://github.com/UplinkMessenger/Uplink/tree/codex/core-work) |
| 12 | Work links | `lib/work`, `lib/github`, `lib/notion` | new `work` | Core | | **In the branch** |
| 13 | Copying a Discord server | `lib/discord_clone` | new `clone` | Core | | [core](https://github.com/UplinkMessenger/core/tree/codex/clone), [app](https://github.com/UplinkMessenger/Uplink/tree/codex/core-clone) |
| 13 | Copying a Discord server | `lib/discord_clone` | new `clone` | Core | | **In the branch** |
| 14 | Games, notes, usage counts, theme codes | `lib/games`, `lib/notes`, `lib/analytics`, `lib/appearance` | new, a file each | Core | | [core](https://github.com/UplinkMessenger/core/tree/codex/small), [app](https://github.com/UplinkMessenger/Uplink/tree/codex/core-small) |
| 14 | Games, notes, usage counts, theme codes | `lib/games`, `lib/notes`, `lib/analytics`, `lib/appearance` | new, a file each | Core | | **In the branch** |
| 15 | Help with signing in, and connection checks | `lib/inbox` | `sign_ins` | Core | 7, 8 | [core](https://github.com/UplinkMessenger/core/tree/codex/signin), [app](https://github.com/UplinkMessenger/Uplink/tree/codex/core-signin) |
| 15 | Help with signing in, and connection checks | `lib/inbox` | `sign_ins` | Core | 7, 8 | **In the branch** |
| 16 | Playing a file while it comes down | `lib/files/file_stream.dart` | new `shared_files/stream` | Core | 2 | [core](https://github.com/UplinkMessenger/core/tree/codex/stream), [app](https://github.com/UplinkMessenger/Uplink/tree/codex/core-stream) |
| 16 | Playing a file while it comes down | `lib/files/file_stream.dart` | new `shared_files/stream` | Core | 2 | **In the branch** |
| 17 | Shared music, recording and spoken words | `lib/voice`, `packages/uplink_voice` | `talk`, new files | Core | 3 | [core](https://github.com/UplinkMessenger/core/tree/codex/media), [app](https://github.com/UplinkMessenger/Uplink/tree/codex/core-media) |
| 17 | Shared music, recording and spoken words | `lib/voice`, `packages/uplink_voice` | `talk`, new files | Core | 3 | **In the branch** |
| 18 | How the app starts, and what a link opens | `lib/main.dart`, `lib/web`, `lib/desktop`, `lib/ui/shell` | `start`, `open_text` | Core 3 | 7, 10 | **In the branch** |
| 19 | Settings and kept choices | `lib/ui/settings`, `lib/standalone`, the files straight in `lib` | `settings` | Core 3 | 7, 18 | **In the branch** |
| 20 | Account and lock on screen | `lib/ui/account`, `lib/vault` | `account/entry`, `locks` | Core 3 | 18 | **In the branch** |
| 22 | Me, profiles and linked numbers | `lib/me`, `lib/ui/people`, `lib/ui/common` | `account/profile`, `me` | Core 3 | 7 | **In the branch** |
| 23 | Friends, adding, inviting and blocking | `lib/friends`, `lib/invites`, `lib/ui/people` | `friends`, `people`, `account/invites` | Core 3 | 5, 22 | **In the branch** |
| 24 | One open chat, of any kind | `lib/chat`, `lib/ui/chat`, `lib/ui/inbox`, `lib/ui/calls/hangout_screen.dart` | `open_chat`, `text/format` | Core 3 | 2, 8, 9 | **In the branch**. Check 0.16.6 drafts, returning words and files after a failed send, changes of account during upload, and very long messages in the last round. |
| 25 | Notices, and what the list and search still decide | `lib/inbox`, `lib/standalone`, Kotlin | `linked`, `list`, `notices` | Core 3 | 4, 10, 24 | **In the branch** |
| 26 | Circles on screen | `lib/circles`, `lib/ui/circles` | `circles/{pages,sharing}` | Core 4 | 2, 3, 6 | **In the branch** |
| 27 | A person's spaces, live chats, polls | `lib/voice`, `lib/automod`, `lib/ui/spaces` | `spaces`, `automod` | Core 4 | 26 | **In the branch** |
| 29 | Direct connections, and how the network starts | `lib/net`, `lib/net/p2p` | `net/{direct,ledger,start}` | Core 4 | 5, 7 | **In the branch** |
| 30 | Ways out, the VPN and the network page | `lib/net/tunnel`, `lib/vpn`, `lib/ui/network` | `net/ways`, `money/vpn` | Core 4 | 6, 29 | **In the branch** |
| 31 | Nearby devices and radio | `lib/net/nearby.dart`, `packages/uplink_routes` | `net/{lan,lora}` | Core 4 | 29 | **In the branch** |
| 33 | Files on screen | `lib/files/ui`, `lib/drop` | `shared_files` | Core 5 | 2, 16 | **In the branch** |
| 34 | Plugins and the marketplace on screen | `lib/plugins`, `lib/ui/plugins_page`, `lib/ui/market` | `packs/{shelf,browse}` | Core 5 | 1, 7, 9 | **In the branch** |
| 35 | Submitting and reviewing plugins, and the authors' kit | `lib/ui/market`, `packages/uplink_plugin_sdk` | `packs/{author,compare,moderation,command}` | Core 5 | 34 | **In the branch** |
| 36 | What plugins make of a message | `lib/plugins` | `strangers`, `list`, `text/offers` | Core 5 | 10, 34 | **In the branch** |
| 38 | The assistant on screen, models and pictures | `lib/ui/assistant`, `lib/claude`, `lib/ai` | `assistant`, `assistant/models` | Core 5 | 4, 5, 11 | **In the branch** |
| 39 | The assistant in a circle, and its browser | `lib/circles/claude*.dart` | `assistant`, `assistant/circle` | Core 5 | 38 | **In the branch** |
| 40 | The TL;DR page, widgets, followed topics | `lib/ui/tldr`, Kotlin | `recaps` | Core 5 | 10, 11 | **In the branch** |
| 41 | Work links and the Discord copy on screen | `lib/ui/work`, `lib/ui/inbox` | `work`, `clone`, `sign_ins` | Core 5 | 12, 13 | **In the branch** |
| 45 | Slack and Discord workspaces | `lib/ui/workspace`, `lib/ui/inbox` | `linked/workspace` | Core 5 | 8, 21, 37 | **In the branch** |
| 46 | Themes, keys, a computer's files, usage, the log | `lib/app`, `lib/appearance`, `lib/ui/look`, `lib/desktop`, `lib/perf`, `lib/dev` | `look`, `settings/shortcuts` | Core 5 | 14, 19 | **In the branch** |
| 47 | The phone link, and the phone's texts on a computer | `lib/desktop/link`, Kotlin | `chats`, `list`, `pair` | Core 5 | 10 | **In the branch** |
| 48 | Google Messages | `lib/gm`, Kotlin | `linked`, `helpers/google` | Core 5 | 47 | **In the branch** |
| 49 | The phone's own texts | `lib/sms.dart`, Kotlin | `chats`, `texts` | Core 5 | 19, 48 | **In the branch** |
| 28 | Money on screen, gifts and the shop | `lib/ui/wallet`, `lib/ui/shop`, `lib/souls` | `money/{pages,gifts,shop}` | Core 4 | 6, 24 | **In the branch** |
| 32 | Reports, feedback, export and the local API | `lib/api`, `lib/safety`, `lib/feedback` | `agents`, `api` | Core 4 | 24, 25, 26, 36 | **In the branch** |

**The update's fixes** are in the branch. They cover a full disk, data kept by an older version and the way back to 0.16.6.

Beside these, Core is making the core's library smaller.

### Not begun

What each part holds, keeps and risks, and what reading its Dart has shown so far, stands in [the notes on the parts](rust-core-parts.md). "After" is only about switching the app.

"New" is Rust that isn't there yet.

| | Part | In the app | In the core | After |
| ---: | --- | --- | --- | --- |
| 37 | The call on screen, recordings, open spaces **In the branch** | `lib/ui/calls`, `lib/ui/space_designs`, `lib/voice` | `talk` | 3, 6, 8, 17 |
| 44 | Signing in to the networks, on screen **In the branch** | `lib/ui/inbox` | `sign_ins` | 15 |
| 43 | Hosting and managing a relay **In the branch** | `lib/relay_host`, `lib/ui/network` | new `hosting` | 42 |
| 42 | App updates **In the branch** | `lib/desktop`, Kotlin, Swift | `update` | 1 |

**Some rules stand in several places today.** One part writes each, and the others ask it: marking all as read (10), how a connection to a network stands (15), what a link or an invite opens (18), a choice's default and whether it is shared (19), sending, with the words given back where it fails (24), whether something is told and how (25), who is in a circle and with which rights (26), what a file is and what opens it (33), whether a plugin is on (34).

## Starting

Two repositories are involved. The app is this one, and everything happens on top of its branch `claude/rust-core` ([pull request 2115](https://github.com/UplinkMessenger/Uplink/pull/2115)), not on `main`. The core is [UplinkMessenger/core](https://github.com/UplinkMessenger/core), pinned here at `native/core`. You need to push a branch to both. If you can't, say so before you begin.

```sh
git clone --branch claude/rust-core https://github.com/UplinkMessenger/Uplink.git
cd Uplink
make bootstrap                               # the pinned parts, then flutter pub get with the lockfile
make examples                                # docs/plugins, which the tests of plugins read
make doctor
git switch -c codex/core-work                # a short name for the part
git -C native/core fetch origin
git -C native/core switch --no-track -c codex/work origin/main
```

- **The core's branch comes last.** `make bootstrap`, `make parts` and `git submodule update` put `native/core` back on its pinned commit, off your branch, without a warning. Don't run them after this. If it happened, `git -C native/core switch codex/work` brings your branch back.
- **Flutter** is the version in [pr-ci.yml](../../.github/workflows/pr-ci.yml). **Rust** comes from [rustup](https://rustup.rs), and `native/core/rust-toolchain.toml` names the version. Inside `native/core` run `rustup component add rustfmt clippy` and `rustup target add wasm32-unknown-unknown`.
- **On Linux** install a C compiler, `ffmpeg` and `libmpv2` too. Rust has to be in `~/.cargo` and `~/.rustup`, because the build inside `flutter test` is not told of `CARGO_HOME` or `RUSTUP_HOME`. If the machine loses the internet later, run `cargo fetch` and `make dart` in `native/core` and one `flutter test` before that.
- **`flutter test` builds the core for release**, again after every change to its Rust. That takes minutes. Get the Rust right with `cargo test` first, and run the app's tests after several changes.
- **One part a checkout, and one `flutter test` at a time in it.** Two break each other. A checkout takes up to 5 GB.
- **Several checkouts on one computer slow each other down.** Set `CARGO_PROFILE_DEV_DEBUG=0` and `CARGO_INCREMENTAL=0`, give `cargo` and `flutter test` `-j 2`, and run one heavy command at a time. If a test of real time fails, run it again by itself before you look for a cause.

Read these before writing anything, in this order:

1. [The core's README](https://github.com/UplinkMessenger/core#readme), above all "A core that runs".
2. `native/core/src/running.rs`: turns, watches, feeds, questions and timers.
3. A part that is done, on both sides. The shortest is `src/open_chat/later.rs` with `keepLater` and `plannedDue` in [app_core.dart](../../lib/app_core.dart). The plainest large one is [`src/circles`](https://github.com/UplinkMessenger/core/tree/main/src/circles) with [circles.dart](../../lib/circles/circles.dart).
4. [app_core.dart](../../lib/app_core.dart), the device's one core, and [its test](../../test/app_core_test.dart).
5. [The plan](rust-core-plan.md), "The shape" and "Rules for every move". Where it and `running.rs` differ, `running.rs` holds.
6. Your part's chapter of [the audit](../reports/rust-core-audit/README.md), which says what has to stay exactly. It describes the code before anything moved.
7. Your part's folder in `native/core/src`, whole. The top of each file says what it holds. Then all of the Dart it replaces, with its tests and every caller.

What the audit and the parts done so far have taught:

- Most of the app is not slow because of Dart. It writes a whole record for one message, works out a whole list for one change, or does a thing twice. Moved as it stands, such code gains nothing. Change what it does.
- Crossing between Dart and the core costs a little each time, so short work done often can end up slower. Keep the data in the core and send only what changed.
- The core's library has grown from 2 to 10 MB. Bring in no dependency without asking.

## How a part is moved

### 1. The rules, where there are none yet

1. List the rules of the old Dart, those in its screens too.
2. Record them. A throwaway test runs the old Dart over many inputs, ordinary, odd and hostile, made from a fixed seed, and writes what it answered to `native/core/vectors/<part>_v1.json`, at most some 400 KB. Record what callers see and no private steps. For what is sent, signed or kept, record the exact bytes.
3. Write the Rust until the recording replays the same, and a small test for each rule that no recording shows.
4. Where the Dart is plainly wrong, match it if other devices or versions go by it. If not, do the right thing and say so in the report, unless it is a [security or privacy fault](#what-must-not-break).

### 2. The engine

A struct in the running `Core`, with one line in `engines!` in `running.rs`.

- Its methods are turns, given `core.now` and what happened. They touch nothing outside. A machine that queues what is to be done (`todo()`) is carried out after every turn and every answer until it is empty. Then the timer is set from its next wake with `Core::later(name, ms, fn)`.
- What it wants of the device is a `questions!` entry. Keep these few, and use those that are there, such as `sign`. Some of today's ask for a rule, or for data that Dart keeps. Add none of that kind, and take away those your part can answer.
- **An answer is waited for one minute.** After that the engine gets none, and a later one is dropped. What can take longer (a piece of a file, a hash, a command, a model) is only told, with a number, and a turn with that number brings the outcome. `schedule_went` is an example.
- After a turn that fails, the core begins again from what was kept. So nothing may live only in memory that can't be asked for again.
- What a screen looks at is a `watch`, or a `feed` where it is a list. A list of thousands crosses whole once at most.
- Calls go in `calls!`, records in `wire!`, lists of names in `names!`, in the module they belong to. **A name is used once in the whole core**, types too. A `Do` with fields doesn't cross: make a question for each kind, or a record.
- Another part of the core is asked by calling its plain Rust function, never through Dart. Where a finished part has no such function, add one small `pub fn` that only reads.
- All that your engine sends to other devices goes in one file, `outside.rs`, and from there straight to the network: `net::board::send` to someone, `net::own::tell` to the account's other devices.
- What they send comes straight to it too: give its kinds of envelope a `Part` in `src/net/kinds.rs`. `can_take` says when the engine is ready for one. Until then it waits there, and its sender is not told that it came.
- `TABLES` in `src/database.rs` is a list of versions. An entry is never changed or moved. To change a table, add one at the end.

### 3. The host

Dart. It has the links to the device. Give your part a mixin of its own (`mixin FilesHost implements Host`) in a file of its own, and add it to `class AppCore with …`.

- **The questions of one turn all begin at once.** Where one has to be done before the next, keep a queue in the host, for each connection or file, or have the engine ask the second once the first is answered.
- **What was kept comes in through a `CorePart`.** Its `begin` runs at the start, and again after every turn that failed. There, end what you were doing for the core before, and give the begin turn all it needs, with your files read again. `_begin` in [circles.dart](../../lib/circles/circles.dart) is an example.

### 4. The Dart class

It keeps its name and what screens read of it, as a mirror: plain fields fed by the feed, with no rule of its own.

- Listeners are told as before. One row that changes never draws a whole list again.
- What a person does calls a turn and is a `Future`. Where a caller read the outcome at once, let it wait, or draw what it already knows. Say in the report where that was.
- Nothing asks the core on every frame, keystroke or scrolled row. The mirror answers those.
- The core gives codes, and Dart has the sentences. Avoid new ones. List any you can't avoid in the report and don't translate them yourself.

### 5. Then delete

The old Dart, its helpers, its stores, and tests of private steps that Rust tests now hold. Look for callers in all of `lib`, `test`, `integration_test` and `tool`, and leave no public name that nobody calls. A rule must not live on both sides.

### How it reads

The owner wants a smaller and cleaner codebase, and reads the diff.

- Short plain names and small functions. No layer, trait or option that nobody uses yet.
- Few comments, in whole simple sentences that say what a thing is. No history, dates, tickets or review notes.
- Take out Rust that nothing calls, but never a check or a limit.
- Use the helpers that are there: `files::{hex, unhex, is_hex}`, `crypto::{is_key, signed_by, derive, same}`, `relays::request` for signing a request to a relay, `text::units` for lengths, `json::Json` for anything signed or kept, `time::{SECOND, MINUTE, HOUR, DAY}`.
- Every screen you touch follows [the ten rules](interface.md).

## What must not break

- **Bytes on the wire, signed words, and the names and forms of what is kept.** Old and new versions talk to each other and share an account. A person can go back to the last release.
- **What comes from the network is hostile.** No panic, no unbounded memory, no unbounded time.
- **A check, a limit or an order in the core is not loosened** to make an old test pass. Ask first.
- **Private keys stay where they are.** Where a phone's key store holds one, the engine asks for a signature and goes on in the turn that brings it. No key, token or message stands in a log, an error, a `Debug` or a kept queue.
- **It runs in a browser too**, which has no threads, files or `std::time`, and on Android, where Kotlin receives while the app is closed.
- **Signing out** in the middle of anything leaves nothing behind. Two accounts on one device don't mix.
- Don't touch `native/p2p`, `native/bridges`, `services/relay` or any other submodule, unless it is in your part. Changing `native/bridges` forces new helper programs on everyone.
- Don't add a kind of key to the `activity` names in [bookkeeping.dart](../../lib/standalone/bookkeeping.dart).
- Never run anything in `test/live`, and nothing against a real relay, chain, model or account. Set `UPLINK_LIVE=0`.
- **Both repositories are public.** If you find a security or privacy fault, in the old code or the new, write it in neither: not in code, a comment, a test's name, a commit or a pull request. The same goes for a change in who can hear, read or open something, or in how it is sealed. Tell the owner directly, in the conversation that gave you the part.
- No release, no deploy, no merge, no push to `main` in either repository. No `Co-Authored-By` or "Generated with" lines.

## Checks

In `native/core`:

```sh
cargo run --quiet --bin bindings             # writes dart/lib/src/core.g.dart anew
cargo fmt
cargo test --quiet --locked --all-features
make check                                   # formatting and clippy
cargo build --quiet --locked --lib --target wasm32-unknown-unknown
make dart
```

In the app, with the folders of `test` that match your part:

```sh
dart analyze lib test                        # a few infos were there before, and no errors
dart analyze integration_test tool           # keep its list from before you began, and add nothing to it
UPLINK_LIVE=0 TZ=UTC flutter test --no-pub -r failures-only test/files test/drop
UPLINK_LIVE=0 TZ=UTC flutter test --no-pub -r failures-only test/*_test.dart
grep -rlE 'package:ghost_messaging/(files|drop)/' test --include='*_test.dart' --exclude-dir=live
```

Among the tests at the top of `test` are those that read the source: which file may import which, and what a browser can't have. The last line finds the tests elsewhere that use your part. Run those too.

- A test that asserts what a person or another device sees is not to be weakened. If it fails, the engine is wrong until shown otherwise. That a test now awaits a command, or pumps once more, is fine.
- **A test makes its own core:** `AppCore(network: routes)..start()` with a stand-in for `Net`, as in [app_core_test.dart](../../test/app_core_test.dart). It waits with `core.running.settled` and ends with `core.end()`. In Rust it is `Device` in `running::tests`. Its `open_again` begins only some engines, so add yours.
- Tests run turns in place, a microtask later. A test of time gives the time through `AppCore.clock`, and never sleeps.
- In a widget test, a future completed in `tester.runAsync` and awaited outside never goes on. Give it `await tester.runAsync(() => Future<void>.delayed(Duration.zero))`, then settle.
- The pictures in `test/expected` are taken on a Mac. A move changes none, so never run `--update-goldens`.
- Tests that host a relay need more than 5% of the disk free. Some tests skip themselves without `ffmpeg` and `libmpv2`, and a skipped test is not a passed one.
- Break five or more of the rules that matter most, one at a time, and see a test fail for each. Write one where none does.
- Measure what happens often once, before and after, with a release build of the core. Say how each side was run, and what got slower as plainly as what got faster.
- GitHub runs the whole suite on a draft too. What is red on [pull request 2115](https://github.com/UplinkMessenger/Uplink/pull/2115) was red before you began.

## Notes on the parts in hand

What the code doesn't say by itself. In the core, the comment on each `Do` says what the host is to do and how it answers.

### Files (2)

**Stays in Dart:** reading, writing and watching files, HTTP, thumbnails, pickers, the player's local server and the disk cache.

**Easily lost:** the line in a space's chat that a file was added, the mark that a download came from the internet, the copy kept of an uploaded file, the choice of a folder (`choice.json`, `space-<room>.json`), and `_keepDrive`, which opens the account's own space once a run because a relay lets one go that nobody opens for 90 days.

- Losing or overwriting a person's file is the worst that can happen. A stop between any two steps loses nothing. What is to be kept is on the disk before the next step, and a file's key before its bytes are sent.
- Folder sync never follows a link and takes the first free name offered. It checks size and hash before a file gets its name, and looks at the stamp again just before it writes over or moves a file.
- Kept names stay: `space-files/spaces/<room>.json` with its `.tail`, `queue.json` with today's English words in `err`, and the folder records with their journals.
- To other devices go `drop.v1` and `pin.v1` through `Net`, and `{"t":"files","seq":n}` in the space's chat room, sealed with the space's key. An account's own files have no such room. A list that is on screen is asked for again every 45 seconds.
- A chat's attachment goes beside a space's files, not behind them, if the host adds it with `chat: true`.
- [account.dart](../../lib/account/account.dart) calls the store and the folder sync when the account is left. Both go on answering it.
- Who may do what in a space is asked of the core. [roles.dart](../../lib/voice/roles.dart) itself is part 27: screens, chats and circles still read it.
- Where a circle's key is missing, the core asks for it, and the list is read again once it came.
- `file_kinds.dart` and `received_file.dart` are compiled into the programs for Teams and Google Chat too (`tool/adapters`), where there is no core. Those have to go on working.
- Measure the first reading of a list as long as a relay allows, and cut it into slices if a turn takes more than some 10 ms.

### Calls (3)

**Stays in Dart:** WebRTC, sound, cameras, notifications, the system's call screen, recording and the voice changers. Of [voice.dart](../../lib/voice/voice.dart) only the call goes. `VoiceChannel`, `SpaceKind`, the routes, `VoiceMember` and `JoinStep` stay, because spaces, circles, agents and files use them. What else is in [channels.dart](../../lib/voice/channels.dart) is part 27.

- The link between two devices is not set up later or more often than today. Two people calling each other at once, a call taken on another device, and a phone asleep end as they do today.
- `relay`, `direct`, `whispers.able` and `whispers.live_mic` are set before `enter`.
- `refuse`, `listen_only`, `lock` and `unheard` are told before `enter`, and again whenever what they were worked out from changes.
- One person's packets reach `Session::heard` in the order they came.
- Where there is no key yet, to seal or to open, `key_missing` is told, and `key_came` once there is. Circles are in the core, so join this in Rust.
- What is said inside a call goes to its room by its `VoiceRoute`. All else goes through `Net`, each in the way it goes today: `call` and `ring` are urgent because they wake a phone, and `channel`, `cancel` and `decline` are not. `answered` goes to the account's own devices in the room `kept`, and `rcs`, `rcc` and `rcq` in the room `live`.
- The lines a call leaves in a conversation are kept as English words, such as `No answer · call`. They stay letter for letter. Beside them only `voice_offers` is kept, under that name.
- `AppCore.inCall` is true for exactly as long as this device is in a call. The choice of a relay waits for it.
- A call can't be begun again from what was kept. If the core begins again during one, the device leaves the call cleanly.
- If a call is left while a whisper plays, wait until its player has closed before opening the gate for the next call.
- Discord's calls use `VoiceSession` too ([discord_voice.dart](../../lib/inbox/discord_voice.dart)), with a key of their own and no relay. They were not recorded, so write cases for them by hand.

### Plugin packs (1)

**Stays in Dart:** the built-in plugins and what they draw, the English sentences for codes, icons and effects, following links, and `TeamReviewer`, which signs with the wallet. `lib/packs` and `test/packs` are the app's looks and not this part.

- A pack is a stranger's code. What it may read, send and draw is decided in one place, and one that is slow, endless or hostile stops alone.
- `InstalledPlugins.instance`, `MarketState.instance`, `PackPlugin` and the plain functions of `format.dart` go on answering at once. Screens read them as they draw, and so do the two files of the sync, `plugin_sync.dart` and `portable_sync.dart`, which are part 7.
- `TagStore` keeps the answer it gets until the text or a switch changes. "Not known yet" must never look like "no tags".
- A pack runs for every message that is shown. Ask for many at once.
- A phone's start waits up to three seconds for a question to the chain where a pack was approved by a wallet. Ask as soon as `Tunnel.useForApp` is done and never before it, as `InstalledPlugins.prepare` says.
- Files keep their names. In the folder of plugins: `store/<id>/<version>/` with `package.ghostplugin`, `approval.json` and `listing.json`, `dev/<id>/` with `package.ghostplugin` and `source.json`, `revoked.json` and `unverified.json`. In `market`: `catalog.json`, `verified.json`, `mine.json`, `packages/<sha256>`, and `drafts/<id>/` with `draft.json` and `shot-<n>.png`.
- So do the choices: `plugins_store`, `plugins_dev`, `plugins_floor`, `plugins_paused`, `plugins_tuned`, `plugin_x<id>`, `plugin_x<id>_<setting>` and `dev_mode`.

Also run `make check AREA=plugins`.

### The assistant (4)

**Stays in Dart:** the shell, the browser's driver, HTTP, sleep watch, reading notes from disk, making pictures viewable, Codex's app server and all sentences. `ClaudeNetwork` stays an `InboxNetwork` with the same members, since `lib/inbox` is under way. `lib/ai/qwen_files_io.dart` still uses `Ollama`.

- What the assistant may do without asking is as strict as today. A person's key for a model's service stays in the key store, and the host adds it to the header.
- `TaskWay` says how each packet goes out. Sent the wrong way, a computer's every beat is kept by the relay and wakes a closed phone.
- A packet counts only if it is sealed, this device runs the account's own network, and it comes from the account itself. Any packet of the account's calls `Chat::retry`, a hello `Chat::ask`, and the calls' `rcq` has a running task said again.
- Every `Send` with a ticket other than 0 is answered with `Chat::sent`, or the list of what is on its way grows.
- A service's answer is handed on piece by piece as it comes.
- The engine shares the chats' database, which `chats_end` closes. It lets go there too and begins again once the chats are open, or the next account's chats can't be opened. Test opening, ending and opening again.
- The chats with Claude and Codex belong to one account. [OwnThings](../../lib/account/own_things.dart) puts them aside when another signs in, and nothing is written or sent once `OwnThings.turned`.
- The last release still reads the old text: `claude_dm`, `codex_dm` and `local_dm`. Also kept are `<name>_desk`, `<name>_dm_read`, `<name>_dm_pinned`, `<name>_pick_model`, `<name>_pick_effort`, `<name>_layout`, `<name>_filter` and `local_ai_enabled`, `<name>_key_desk` in the key store, and a task's files in `DeskProfile.taskLogsDir`.
- [claude_fix.dart](../../lib/circles/claude_fix.dart) builds on `ClaudeAgent.work` and `ClaudeShell`. Switch it too, or keep both until it is.

### Summaries and topics (11)

**It replaces** most of `lib/tldr` and `lib/topics`, and `summaries`, `summary_pacer`, `summary_prompt`, `summary_sync` and `tldr_cache` in `lib/ai`. In `lib/ui/tldr/home_widgets.dart`, `_WidgetSheet` goes: `widgets::sheet` works out the same.

**Stays in Dart:** what runs a model (`local_ai`, `qwen*`), handing the finished sheet to the launcher, translated words, the time of day here, and the screens in `lib/ui/tldr`.

- What a person said goes to no model but the one they chose. Codes for signing in never do.
- For the day: `touch` on a change, wait for `wake`, ask `due`, read each chat, and give back every one with `put`, empty ones too. A change of who is blocked touches every chat and drops the week.
- Before a chat is read for the day, the week or a map, `ahead::Closed` is filled in and closed chats are left out.
- Answers travel between a person's devices as today: the envelope `summary-batch` in the room `kept`. `Kept::heard` is given the account whose seal was on it.
- Kept names stay: `send_phone_summaries`, `use_desktop_summaries`, `summaries`, `chat_map_summaries`, `pace_summaries`, `tldr_layout_v1`, `tldr_hidden_v1:<community>`, `tldr_dashboard:<community>`, `map_folds_<chat>`, `map_bookmarks_<chat>` and `local_topics_v1_<hash>`. `summary_inbox_<owner>` is read with `take_over`. `summary_<number>`, `tldr_summaries_*`, `tldr_week_*` and `map_summaries_*` are read no more, and cleared.
- The launcher is given nothing while the app is locked, previews are off or the account has changed. Rows of widgets keep their hashes.
- Messages of friends, spaces and the open chat are in the core. Read them there. Other apps' chats come in through Dart until part 8 is in.

## Handing back

How a part comes in stands under [Who has what](#who-has-what): the core first, straight onto its `main`, then the app onto `claude/rust-core`. Never into the app's `main`. Releases and deploys are the owner's.

In a conflict:

- `core.g.dart`: take either side, then write it anew with the bindings command.
- The lists in `running.rs`, `lib.rs` and `app_core.dart`: keep both sides' lines. In `TABLES` the base's entries come first, then yours.
- `native/core` here: the newer commit of the core's `main`.

Bring your part's row up to date here and in [How far this is](rust-core.md#how-far-this-is). Say with READY in your chat, in a few plain sentences:

- What moved, what is gone, and what stayed in Dart and why.
- What a person, another device or a kept file sees otherwise, and why.
- TO TEST: what was not checked, the dangerous first.
- New sentences of the app, if any.
- What is not done. What would someone writing a UI in Swift still have to write?

### Carrying on what someone else began

A part may be handed over half finished, as branches of the same part in both repositories. Set up as above, but in place of the last three commands:

```sh
git switch codex/core-files
git -C native/core fetch origin
git -C native/core switch codex/files
```

1. Bring in both bases.
2. Read the pull requests and the whole diff beside the Dart it takes the place of, before changing anything. Take it that something in it is wrong.
3. Run the part's tests, and compare what fails with what the pull request says.
4. Finish it, and hand it back like any other part. Whoever began it makes no more changes to it.

## A prompt to begin with

```text
Read docs/development/rust-core-handoff.md and docs/development/rust-core-parts.md in
UplinkMessenger/Uplink on the branch claude/rust-core. You are the chat "Core 3". Take its
parts as "Who has what" says: as many at once as you have helpers, one part each, each in a
clone of its own. Write the core's side of all of them first, then switch the app. Follow
that section to the letter on what to run and where to push.
```
