# The plan for one Rust core

**Status: draft.** What Uplink knows and does moves out of Dart into one Rust library. Flutter draws, animates and listens. This page says what that library looks like, what moves when, what each move deletes, and where it would be right to stop. [How the core works today](rust-core.md) is a page of its own, and [the audit](../reports/rust-core-audit/README.md) has the evidence, part by part.

Seven readers were then asked to break this plan, each from one side: Dart, phones, storage, the browser, the engines, the SDK, and whether it is worth doing at all. None of them stopped it. What they found is worked in below, and it changed the order of the work, the storage and the browser most.

## In short

- **Speed is a reason for some of it, not for most.** Signatures and keys take 10 to 105 times less time in Rust, and that part is done. Storing rows, not whole files, ends the largest writes. Most of the rest of Uplink is waiting for a network or drawing, and Rust shortens neither.
- **The larger gain is one copy.** Rules are written two to fifteen times today, in Dart, Kotlin, Swift, Go and the SDK, and where no shared examples hold the copies together they have drifted. Another face, such as a native Mac app, would have to write all of it again.
- **About 157,000 lines of Dart could leave**, of 407,000 with the packages, before counting what comes back to call the core. The screens, about 170,000 lines, stay. The other 80,000 or so do neither: they start the app, are the plugin interface, speak to each system's own classes, or are not worth moving.
- **Dart grows faster than a slow move would shrink it.** Outside the screens it gained 47,749 lines in eleven days of December 2026. So from the day a part starts to move, new logic there is written in Rust, or the move is never finished.
- **All of it moves.** Matt decided so on 25 December 2026: the interface is to be almost only an interface, the big parts first among them, which are messages, the database, the network, circles and spaces. Stages 1 to 4 would pay for themselves with Flutter as the only face. Stages 5 to 9 pay once there is a second face or a shared SDK.

## The shape

```
 a face        Flutter      Kotlin with no screen     a command line     the SDK
                  │                  │                      │               │
 the door        calls · watches · questions        (generated for each language)
                  │
 world        the store · sockets · files · helper programs · the clock
                  │
 engines      conversations · people · rooms · circles · account · calls · transfers
                  │
 rules        messages · signed forms · rosters · search · text · keys and seals
```

Each layer may use the ones under it and never one above. A test reads the `use` lines and fails otherwise.

| Layer | What it is | What it may not do |
| --- | --- | --- |
| Rules | Plain functions: bytes in, answer out. Builds for a browser. The part an SDK can share | Read a clock, touch a disk or a socket, keep anything |
| Engines | What Uplink does. Something happened goes in, with the time. Rows change, and a list of things to do comes out | Reach the world themselves |
| World | Does what the engines ask: sends the bytes, wakes them in time, keeps the rows | Decide anything |
| Door | The one way in and out | Know what a message is |

An engine **reads and writes rows through a transaction it is given**. Everything outside, such as sending, waking and asking, is something it returns. A test can then run a week of a chat in a millisecond, with a clock it turns by hand and a store in memory, and the same engine runs in a browser.

Most engines are plain state machines. Work with many waits in it, such as signing in or moving a file, may be written as a **job**: an `async fn` on the core's own small executor and the same given clock. A job reads its state again after every wait. Whatever has to survive a restart is a row, never a job half done.

Engines call one another directly, in one fixed order, inside the same turn. One change to a circle touches its room, its calls and its keys together, and a queue between them would let them disagree.

It stays **one library with one door**.

## The door

There are three kinds of call and two things the core sends. All are written once, in Rust, and the code for each language is generated.

| | Who waits | Where it runs | For |
| --- | --- | --- | --- |
| `now` | The caller | The caller's thread | Short rules that keep nothing: what a text means, a hash, one signature. There today |
| `aside` | Nobody | The core's own threads, in any order | Heavy work that keeps nothing: seal a file, stretch a password. There today |
| `turn` | Nobody | The core's one state thread | Everything that changes or reads what the core keeps |
| Watch | | Sent to the face that asked | A list or a value kept level with the core's own |
| Question | | Sent to the one that can answer | A secret, a signature, a prompt, a notice to show, a sound to play |

There are no loose events. What failed is on its row. Ringing is a watched value with an end time. What must happen once, such as a notice or an effect, is a question to one face, with a number and an expiry, so it can neither play twice nor be lost in silence.

```rust
calls! {
    turn {
        /// Sends `draft` to `chat`. How it went shows on the row.
        pub fn send(core: &mut Turn, chat: ChatId, draft: Draft) -> Result<MessageId, NoSend> { … }
    }
}
watches! {
    /// The rows of one chat around `from`, newest last.
    pub fn chat_rows(core: &Kept, chat: ChatId, from: Place, count: u32) -> Vec<ChatRow> { … }
}
```

```dart
final rows = core.watchChatRows(chat: chat, from: Place.newest, count: 64);   // null until the first window
await core.send(chat: chat, draft: draft);
```

### Rules of the door

1. **A turn never waits.** It answers with an id or a refusal. What takes time is started, and its end is a change to a row.
2. **A face reads what it was sent.** Nothing asks the state thread while a frame is being built. A row carries the name, the face and the rights it is drawn with. Today rows look those up by id as they are built.
3. **One parcel at a time.** A parcel holds the watches that changed and then the answers. The core sends the next when the face has taken in the one before. Dart sets every watch in it first, then tells the listeners, then completes the answers, so nobody sees half a change. A face that draws nothing says so, and gets only answers and questions until it is back.
4. **A watch sends its whole window, and each row has a number that changes when the row does.** Where the number is the same, the generated reader hands back the same Dart object, so a screen that skips rows it knows goes on skipping them. Pictures cross by name and are fetched once.
5. **A watch starts with its first listener and ends after its last.** Two widgets that ask the same thing share one. `move(from, count)` keeps the old window until the new one is there. `guess(value, until: turn)` shows what a person has just done before the core has said so, and drops it when the core answers.
6. **A chat is two watches.** Its rows, in a window. And its shape, for the map beside it: the id, time, sender and a few flags of every message, in packed columns. The shape is the one list that is sent as changes from the first day.
7. **Codes, never sentences.** Uplink speaks 27 languages, and their phrases are gathered from Dart. The core answers `NoSend::Blocked`, and Dart words it.
8. **Ids are types.** A chat, a message, a circle and a space cannot be mistaken for one another, on either side.
9. **Every fault is somebody's.** A refusal is the world outside. A fault is a mistake, ends one call, and names only a place in the source.

A turn marks the things it changed, such as this chat or that circle, and each watch names what it reads. Only those watches are worked out again.

### In a test

A widget test has a clock of its own and never waits for a thread. So under a test the core starts none. A turn runs where it is called, its parcel is handed over as a microtask, and the core's next wake is one `Timer` of the test's own clock. `pump(duration)` then moves the core too. Chats are put on a screen by handing the core rows. 145 of the 622 widget test files write a stand-in for a relay, a phone or a network today, and those stand-ins sit on the parts that go behind the door.

## The host and the faces

What answers a question on a phone is sometimes the process and sometimes a screen that comes and goes, so there are two kinds.

- **The host** is one for the process, and is handed to `open()`. It gives secrets, asks the system to wake the app, and keeps the app alive while something must finish. On Android it is Kotlin with the app's own context. Elsewhere it is Rust itself, wherever Rust can call the system.
- **A face** draws, and answers prompts, notices and sounds while it is there. It says goodbye when it closes. A Dart face has a finalizer that says it for one that dies. Its watches then end and its open questions go to the next face. A call's media is never handed on that way: the call is told it is gone.

Every question has a deadline and one of three answers: done, refused, or not now. It may be asked twice without harm.

| What the host and the core say | Why |
| --- | --- |
| The core: `Busy` and `Quiet` | Something must not be cut off, or nothing is left to do. Android's job ends on `Quiet`, and an iPhone's background task begins and ends with the pair. Today Kotlin waits a guessed time |
| The host: `put_away(ms)`, `wake(ms)` | How long the system allows. The core finishes or gives up inside it, commits, and lets go of the database. iOS ends an app that sleeps holding its lock |
| The host: the network changed, the app was seen, less memory | Told once, not listened for in many places |
| The core: `wake_no_earlier_than(time)` | A hint that may come late or never. The core keeps the time in a row and does what is overdue whenever it runs |

`open(folder)` gives a core. Asked again in the same process it gives the same one, because Android has a second Flutter engine for a chat bubble and Kotlin that runs with no engine. **A second process is refused** by a lock that the system releases when a process dies. A command line beside a running app talks to that app. A test can open twenty cores in folders of their own, and `close()` ends one.

Between `open()` and ready the core says which it is: waiting for its key, importing, unreadable, or in use elsewhere. An import of conversations never starts in a wake with no screen, which has seconds. Android shows its notice, the message stays with the relay, and the import waits for a person.

## Order and threads

| Thread | What it does |
| --- | --- |
| The caller's | `now` calls |
| State, one | Every engine and every turn, one after another, and the one connection that writes. No locks, no surprises about order |
| Aside, as many as processors | Sealing files, pictures, passwords, lots of signatures |
| Readers, two | Search, export, history handed to another device |
| Network, one | Sockets, on tokio, which iroh and Arti already need |

**The person goes first.** What a face asks goes ahead of what a relay brings. Everything that arrives stands in a lane of its source: a room, a friend, an outbox. The lanes take turns. A lane whose first item waits for a job or a question stands still while the others go on, so order inside a lane is never lost. A full lane stops reading its socket, and drops nothing.

**One signature is checked inside the turn.** It takes 102 µs on a Mac. Only lots go aside: 5,000 messages take half a second.

**Several waiting turns share one commit.** A face sees a turn at once, before the commit. What depends on it being kept is held until after: an answer to a relay, the relay's place, a notice, a person's own message on its way out. Today four parts of the app each keep that rule by hand, in their own way: spaces, circles, the hub link and the seen lists.

**A fault ends a turn, not the core.** The transaction is dropped and the engines are loaded again from what is kept. What came in is counted before it is worked on. At its second fault it is set aside with its bytes, and its lane goes on, so no packet can stop the app for good.

One scheduler keeps every timer. What belongs to a chat or a circle ends with it. It compares with the wall clock whenever the app is seen or the network changes, because the clocks Rust uses stop while a phone sleeps.

## What is kept

- **SQLite, built in**, through rusqlite 0.42. Arti in the direct-connection library already brings that version and accepts no newer one.
- **One database for an account, in the app's own data folder**: Application Support on Apple systems, `no_backup` on Android, the local data folder on Windows, `XDG_DATA_HOME` on Linux. Never the folder `keptDir` names today, which is a cache the system may empty. A test on each system holds it.
- **Out of every backup**, because old message keys must never come back to life. That leaves a question for Matt about new phones (below).
- **Encrypted by page**, with a key from the system's store. A search index holds the words, so sealing single fields would not do. Two ciphers are to be built and timed on a phone before one is chosen. SQLite3MultipleCiphers goes first, since SQLCipher needs OpenSSL everywhere but on Apple.
- **Search over everything held.** The index keeps no words of a message that was deleted. It needs a word splitter of its own, for Chinese, Japanese and Thai.
- **Two grades of kept.** *Committed* is enough where a relay can send it again, since the relay's place is in the same file and both go back together after a power cut. *On the disk* is for what nobody else can give back: keys, a person's own message, an answer that lets the sender stop offering it.
- **A version number**, additions only for 30 days, and an older build that meets a newer database refuses it instead of writing to it.

| What can go wrong | What the core does |
| --- | --- |
| The key is refused | Does not start, says so, tries again |
| The key is gone and the database is there | Sets the file aside. Never makes a new key over it. Signs in and asks the account's other devices |
| A commit fails, or the disk is full | Lets out nothing that waited for it, takes no more from the relay, and shows "not saving" |
| A page is damaged | Sets the file aside, copies out what still reads, asks the relay and the other devices for the rest |
| A person signs out | Deletes the database with its `-wal` and `-shm`, what was set aside, the old files and the key |

Kept without waiting for the disk, one message takes 47 to 147 µs on a Mac, with no cipher. That figure flatters. It has to be taken again with the cipher and a full wait, for one message and a burst of 500, on a middling Android phone and an iPhone. Today one message writes the whole record.

### The import

1. **One release before**, the app goes on as it is. The core builds the database aside from the same files and throws it away. Dart, still the owner, compares a hash of each conversation from its own reading. A difference is something a person may report, as counts and never as words.
2. **Then the switch**, on Matt's own accounts a week ahead of everyone else's.
3. **For 30 days the core also writes the old format**, once a day and when the app is put away. It is output only. That 0.16.6 opens the file is proved before the import ships.
4. The database remembers the length and hash of every old file. One that has changed since, because an older build ran, is taken in again by the way history from another device already is.
5. The first message deleted after the import removes the old files, as signing out does.

A row that can't be read is left out and does not fail the rest. Half an emoji, which Dart strings can hold and Rust's cannot, becomes the mark for a letter that can't be read (�), in the old form too.

The import looks first at the room on the disk, where the system says how much there is: everywhere but Windows. With less than twice what the old file takes, or where the disk turns out to be full, nothing is changed. An iPhone or a computer then says about how much has to be free, and starts nothing. An Android phone goes on without its chats with friends and asks for room as one is opened. The conversations leave the old file only once the old form is written beside it, or that file has a second name there.

On Android, Kotlin reads and writes some choices while no core is open. What belongs with messages goes into the database with them. The settings stay where they are until their Kotlin readers ask the core, and move last.

## Keys

- A private key is made, kept and used inside the core. A face holds its name, never its bytes. Until stage 6 that is not yet so: a `now` call keeps nothing, so Dart hands over the key each time.
- Where the system keeps a key that may not leave, signing has two steps: the core says what to sign, the host brings the signature. Every engine that signs allows for that from its first day.
- **Two libraries of cryptography**, the same on every system: RustCrypto, and Cryspen's libcrux for ML-KEM. RustCrypto is not the fastest. ring checks a signature in 27 µs against 102. When `native/p2p` joins the core, ring comes with it and can be weighed again. RustCrypto's own newest P-256 checks and agrees at about half the speed of the version before, so an update is timed before it is taken.
- Every key, signature and sealed thing carries a number for its method, so that changing one is an addition.
- What is signed or sent today stays the same to the byte, held by recorded examples.

## In a browser

The world is JavaScript in a worker: the store, the socket, `fetch`, the clock, random bytes and one timer. Only prompts go to the page, and what a call needs, since WebRTC exists only there.

| Copy of the core | For | If it faults |
| --- | --- | --- |
| The page's | `now` calls | A new one. It keeps nothing |
| The state worker's | Turns, watches, questions | Loads again from what is kept |
| A third | `aside` work. Started when first asked and ended when idle, which gives its memory back | Costs one call |

- **The store answers at once.** SQLite over the browser's private files is tried before stage 2 fixes the form of a watch, cipher and Safari's private windows included. If it fails, the worker reads today's sealed records into memory as it opens and only writes later. Either way no engine waits for a read.
- **One tab at a time**, by the page's lock. Handing over, the page asks the worker to finish, waits for its last write, ends it, and only then lets the lock go.
- **Every copy has a number**, and its answers carry it, so that a late one from a copy that has ended is dropped.
- **Size.** The core was 421 KB on the wire before stage 1, and the app's script 3.7 MB. Nothing holds either today. A limit in CI is to hold both together, since that is what a visitor waits for. Work on pictures and files can be a second file, fetched when first needed.
- **Names by content.** The core and its worker are to be named by what is in them, as the app's script is, and the build before stays on the server for pages still open.

Every app that uses this package in a browser has to call `core.open()` as it starts and build the core for the web. Uplink Admin needs both before its pin moves ([the list](rust-core.md#in-a-browser)).

## One library

`native/p2p` (direct connections, Tor, the VPN) becomes part of the core in stage 5. It is 13.6 MB for a processor against the core's 2.1, brings tokio and SQLite, and has a loader, memory rules and a command layout of its own that all go. One part of its loader stays on Android: the system's own context, which finding an address needs.

It goes in behind a Cargo feature, `network`, on for releases and off for a test run, or every test would wait for 700 crates in place of 75. The calls stay in the table and answer "not in this build", so there is one contract. Each checkout has one cargo folder, shared by the hook, `make core` and CI's cache. A folder shared by a whole machine could hand one checkout another's core.

What stays apart: the sound engine (`native/voicefx`), which runs inside WebRTC's 10 ms callback and may not wait; the Go helpers for other networks, which stand on Go libraries and in part on another licence; llama.cpp and TDLib.

## The SDK, and a repository for the core

The [SDK](https://github.com/UplinkMessenger/sdk) has a Rust crate of 14,720 lines that speaks a dialect of the app's protocol, and copies of it by hand in TypeScript, Go and Dart. What the two can share is **the rules layer**: message forms, signed statements, rosters, seals, links and cards. It has no sockets or clock in it, so it builds for a browser and can sit under both. Engines and the store are the app's own.

| Step | What | Why there |
| --- | --- | --- |
| 1 | Names and keys of a space, text cuts, links and cards | Small and pure. Cuts must be by UTF-16 units, as the app cuts, or signatures differ |
| 2 | Rosters and rights | The two readers must be run on the same cases first. They have only been compared by eye |
| 3 | Signed packets, both dialects | `sg` and `sl`/`sh`/`se` stay two forms of one thing |
| 4 | Automod's `check` and `check_name` | Only when the SDK will use it: on its own it adds a language and takes away no copy |
| 5 | The room itself | Last and largest. The history, reactions and pins of the two differ in shape |

The Rust SDK keeps its published names and becomes a thin shell: a socket, a clock and these rules. TypeScript can follow as WebAssembly once the size is right, since today's whole script is 335 KB. Go and Dart stay written by hand and held by the recorded examples, because binding them would force every user to have a C compiler. Game engines keep the C door they have.

**Should all of the Rust live in one repository, with each face built on it?** Yes, and it does since 25 December 2026: [core](https://github.com/UplinkMessenger/core), which Uplink pins as a submodule. What this plan advised before was to wait with all but the rules, and its reasons are what to watch for now.

| | When | How |
| --- | --- | --- |
| The rules | From stage 3 | A crate of its own in that repository, `rules`, published to crates.io. The SDK takes a version when it wants one. One change stays one pull request, and the two libraries that are both named `uplink_core` never have to meet |
| The door, the engines and the world | Now | Beside the rules. The cost is that each change to the door is two commits and a pin to move, on every day the door still changes |

One tie to the app is left in it: the door names the app's Kotlin class.

The public [crypto](https://github.com/UplinkMessenger/crypto) package stays as it is, in plain Dart, for programs without the core. The app's own is [packages/crypto](../../packages/crypto/) and asks the core.

The relay takes no packages and stays in Dart, so it goes on being a second writer of every signed form. Each form that moves needs its examples in the relay's own tests in the same change.

## The order of work

Three numbers belong to a stage: the Dart that goes, the Dart that comes back to ask the core, and the Rust. The first two stages are counted. For the rest, "goes" is the audit's count, rounded, and the other two are not known yet.

| Stage | What | Dart goes | Dart comes back | Rust added | Who notices |
| --- | --- | ---: | ---: | ---: | --- |
| 0 | One library, one door | 5,277, and 520 in other languages | 1,236 | −131 | Nobody. Done in this branch |
| 1 | Keys and seals | 6,047, and 320 of JavaScript | 2,536 | 1,046 | Everyone who signs, joins or catches up. Done in this branch |
| 2 | The core learns to speak | 574 | 290 | 1,023 | Nobody. Done in this branch |
| 3 | Rules that delete a copy at once | 8,000 | | | Few. One answer in place of several |
| 4 | Friends' messages and the database | 6,700 | | | Everyone with long chats |
| 5 | The network | 26,500 | | | People coming back after a while away |
| 6 | People, spaces, circles, account | 40,000 | | | Large circles |
| 7 | Other apps' chats, and the list of chats | 17,400 | | | Busy linked accounts |
| 8 | Files and calls | 15,000 | | | Large uploads, recordings |
| 9 | Assistant, plugins, money, settings | 40,000 | | | Few |

Beside the stages, and before most of them: **what can go today**. Each chapter of the audit ends with a table of code nobody calls and of copies that are equal byte for byte. None of it needs Rust.

### Stage 1. Keys and seals

P-256, HKDF, AES-GCM, ChaCha20-Poly1305, SHA-3, ML-KEM, the account's own keys and the packets built from them, as `now` calls. Stretched passwords and lots of signatures go `aside`. This was the largest gain in speed for the least code, and needed nothing the core lacked.

| Compiled, on a quiet Mac | Dart | Rust | |
| --- | ---: | ---: | ---: |
| A new key | 2,510 µs | 24 µs | 105× |
| Sign | 2,540 µs | 28 µs | 91× |
| Agree on a key | 2,580 µs | 96 µs | 27× |
| Check a signature | 1,060 µs | 102 µs | 10× |

- **Went:** pointycastle, the hand-written curve check, AES, SHA-3 and ML-KEM, the browser's own password stretching, and the worker isolates each of them kept.
- **Held by:** examples made by 0.16.6 before anything was touched. What 0.16.6 sealed opens, and 0.16.6 opens what the new build seals, for every form in use.
- **Still to time:** a middling Android phone, an iPhone and Chrome.

### Stage 2. The core learns to speak

The smallest door that can carry a real screen, and it is in this branch: turns, answered one after another on a thread of their own; a parcel after each answer, with what is to be kept, what the watches now see, what is asked of the host and when to wake; a given clock; and as many cores as are opened. A turn that fails takes its core with it, which is opened again from what was kept.

It is smaller than what is drawn above. Everything that happens in it so far begins with a turn somebody asks for, so nothing has to be sent unasked, and lanes, parcels held back, "not now" and a guess before the answer wait for their first user, which is the network. So does a store of rows, which comes with stage 4.

1. **The order of the rail** was first, with its sync between an account's devices. The kept order is a watch, and arranging what is there is a `now` call asked while drawing. It is held by runs recorded from the Dart that went.
2. **A space's outbox** is second, with stage 4's store, because it has everything the rail lacks: a relay, a retry, and something a person must not lose.

**Done when** 5,000 recorded packets are replayed with taps in between, the core stopped and opened again at every step, and one packet among them that faults every time.

### Stage 3. The rules

Only rules whose old copy goes in the same change: what a text means, sign-in codes, spam, kinds and hushing, which end Kotlin twins; scams; signed requests; home records. Space and circle rules wait for stage 6 and the relay's messages for stage 5, because Dart would go on needing them until then.

**The first of them is in this branch:** what a text from a stranger is, for the list's filters, scams on the linked networks and Android's notifications. 699 lines of Dart and 202 of Kotlin went and 233 came back, for 1,018 of Rust with its tests. The gain is one answer in place of two that could differ, and a list that sorts at once:

| One text, on a Mac | Dart | Rust |
| --- | ---: | ---: |
| Its kind, spam and scams | 116 to 140 µs | 1.0 to 2.4 µs |
| Each of the first 64 after a start | | 13 to 16 µs |
| Making the rules ready, once, on another thread | | 3.4 to 3.9 ms |

- **Held by** 18,115 texts answered by the old Dart first. What differs was meant: a phrase no longer counts in the middle of another word, a curly apostrophe is an apostrophe, `µg` is no hidden letter, and an emoji in a gap is one letter.
- **Costs** 0.5 MB in the library.

About 250 patterns look behind or ahead, which Rust's engines do not. All those edges were the edge of a word. So the text is read once into plain letters, and every pattern is tried together wherever a word may begin. One automaton let loose over the whole text was no quicker than Dart: 500 µs and more, because on texts that differ it never sees the same state twice. That is worth knowing before the next rules with many patterns.

### Stage 4. Friends' messages and the database

**The rules and the database are in this branch.** Every message with a friend, sent and received, goes into the core and is kept by it: a row in SQLite, or in a browser one of the sealed blocks the page keeps. The core knows what has come before, what is unread, what the account's other devices have read, and what the person pinned, muted, archived or half wrote. Dart asks, and draws the answer.

Each figure is for one message on a Mac, in a chat that already holds 200,000:

| What | Time |
| --- | ---: |
| One comes in | 0.11 ms |
| One goes out | 0.07 ms |
| The newest 60 read | 0.02 ms |
| The app opens its messages | 0.14 ms |
| The move to the database, once | 2.3 s |

- **Held by** 23,057 steps answered by the old Dart first, each compared after it, with the core opened again at every third. One thing differs, and is meant: notes that were deleted and made again stay as the person last pinned them.
- **The files.** `secret-chats.key` stands beside `standalone.json`, `username_chats.db` on Android, `own/chats.db` on a computer that follows its phone. Android's backup leaves it out.
- **Going back.** The old form is written at the first start, as the app is put away (at most once an hour), and a second after something is deleted. Version 0.16.6 reads it. What that version goes on to write is taken in when this one returns, and what it deleted goes here too. New messages and chats keep the numbers they had there. The app leaves no log file behind each time it is put away.
- **A damaged database** is set aside, wherever the damage is, and the conversations come back from the old form.
- **A full disk.** Nothing is taken in that can't be kept: a friend's message is asked for again until there is room.
- **One core runs for the whole app.** The rail and the conversations are parts of it, and the network, spaces and circles join them. The list of chats is told only which lines changed.

**Not in it yet:**

- The cipher. The database is as open to this computer's user as the JSON was, no more and no less.
- The words of one search over everything, and the linked networks' messages in the same file.
- The other choices, still in `standalone.json`.
- **The list of chats.** A join lives where all its parts live, and most of what that list joins is still in Dart until stage 7.

### Stages 5 to 9

By stage 5 a message is one row, the rules that had copies have one, and the core has a door that has carried real screens. The rest is planned in detail when its turn comes.

**Stages 5 and 6 are taken together, in three steps:**

1. **The rules, in Rust alone.** Packets and their keys, the connection to a relay as a machine that is told what happened, the choice of a relay, what an account signs, what is said in a space and by whom, what is kept of it, a circle's record and its keys. Each was first recorded in the Dart, then held to the recording, then broken on purpose to see that a test fails.
2. **Five engines, and the app switched to each:** the network, a space's room, circles, people, and how friends' messages travel. A Dart class keeps its name and what screens read of it, and holds no rule. Sockets, the system's keys and notices stay with it.
3. **The wires between them pulled inside.** Until then one engine reaches another through Dart, as the old classes did.

| Stage | In order |
| --- | --- |
| 5. The network | `native/p2p` in; the relay connection with Tor and hops; packets and the switchboard; forward secrecy; the account's room and homes; the local network and LoRa; direct connections; **one way out for all HTTP**, which files, plugins and the wallet wait for |
| 6. People and places | Friends; the shared record; an account's own devices; the rules, records and keys of spaces and circles; a space's room; the lists of both; the account last, and whole |
| 7. Other apps' chats | One client for the helpers, which stay programs of their own; when each network is asked whether it answers; sign-ins that reach every device; the shared model; then Matrix, WhatsApp, Signal; Telegram; **the list of chats** |
| 8. Files and calls | The Files list, client and transfers; streaming; folder sync; then the call as a machine with WebRTC outside it |
| 9. The rest | The assistant's record; kept summaries; wallet; app lock and vault; packs; settings pages described as data |

**At the end** an Android notification is made with no Flutter engine, and a small command line signs in, lists chats and sends a message. It is the proof that another face can be built, and a tool for tests from stage 2 on. A closed iPhone is outside this plan: saying who wrote needs an extension, which is another process with little memory.

## Rules for every move

1. **Recorded examples first**, from the code that is about to go.
2. **New logic goes where the old is going.** From the day a stage starts, new logic in its folders is written in the core. A test holds those folders' Dart line count, which may only fall.
3. **One owner at a time.** Never two writers of one file, table or room.
4. **The same bytes first.** A better format is a move of its own.
5. **A whole path, not a function in the middle.** Data that crosses and comes back costs what was saved.
6. **The old copy goes in the same change** where nothing is kept on a disk or sent. Where something is, it goes when 95% of people have the new version, on a date written down at the start.
7. **No release holds half of a part.** One goes out nearly every day from main. On this branch several parts move at once, and each comes in whole, with its Dart gone and its tests passing.
8. **Count every language, and what comes back.** A move that deletes Dart and adds more Rust than it took away has to say why.
9. **Promise processor time, not instructions,** and measure the whole app. Seven earlier moves cut instructions by 40% and processor time by 19%.
10. **The tests move too.** There are 360,057 lines of them. About 573 files need a stand-in for the core or become Rust tests.

### What would stop it

- A lost or doubled message in an import.
- More lines in all languages together after two moves.
- Dart outside the screens still growing two weeks after rule 2 begins.
- Two releases taken back because of the core.
- A door that needs hundreds of widget tests rewritten before one screen is better for it.

## What was considered

| Instead of | Why not |
| --- | --- |
| flutter_rust_bridge | Its generator is good, but it writes Dart only, and Kotlin with no Flutter is half of the point. In a browser it needs `eval` or blob workers, which the page forbids. Our generator is 171 lines, and is ours to keep |
| UniFFI | Kotlin and Swift, but no Dart for a browser |
| JSON or protocol buffers at the door | A hundred rows without pictures take 161 µs from JSON and 13 packed, in compiled Dart on a Mac. Both sides are built together, so nothing at the door has to be read by another version |
| Sending only what changed in a list | A whole window is cheap and can't drift. A number on each row gives what differences would: the rows that are the same stay the same objects |
| The core as a program of its own | An iPhone allows none. Everywhere else it adds a way to fail |
| More Dart isolates | Handing over a large record costs the screen's thread as much as the work. Data has to live where it is worked on |
| A new app beside the old | Others took two years over it, with two apps in the shops |
| The relay in Rust | It costs 9 µs a delivery, takes no packages, and is the best test the core's client will have |

## Questions for Matt

Each has a recommended answer, and none stops stages 1 to 3. [The audit](../reports/rust-core-audit/README.md#smaller-questions) lists smaller ones.

1. **Which face comes second?** It decides what the core has to be able to do without Flutter first. Recommended: a command line, which tests can use from stage 5 on.
2. **What does a new phone receive when messages are in a database that is in no backup?** Recommended: at first, what the account's other devices hand over, and the release says so. Later, a sealed copy of a person's messages alone, under a key made from the account's words, which a transfer between phones may carry.
3. **May the rules be published on crates.io, and under what name?** A published name and version cannot be taken back. Recommended: yes, in stage 3, as `uplink-rules`.
4. **From which date may very old pairings and builds be asked to update?** About 500 lines exist only for them. Recommended: 90 days' notice from the release that says so.
5. **A VPN on an iPhone: Uplink's own traffic, as everywhere else, or the whole phone?** The first drops 3,368 lines and a Go build. Recommended: the first.
