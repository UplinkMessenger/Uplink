# One Rust core under every screen

What Uplink knows and does is moving out of Dart into one Rust library, so that Flutter only draws and animates. This page is how that library works today and how far the move is. [The plan](rust-core-plan.md) says where it is going and in what order, and [the audit](../reports/rust-core-audit/README.md) what was found in the code before it began.

## Why

- **Speed.** Work that holds up the screen, or keeps a computer's processor busy, leaves Dart.
- **More than one face.** A command line, a native Mac app or a widget could sit on the same core, because nothing in the core knows Flutter is there.
- **Less code.** Today the same thing is often written two to four times: in Dart, in Rust, in Kotlin or Swift, and again for the browser. Each move ends with the old copies deleted.

## How it works

The core is one folder, [native/core](../../native/core/): the crate, the Dart package that asks it ([dart](../../native/core/dart/)) and the worker a browser runs it in. In the app it is one library, `uplink_core`. Flutter builds it whenever it builds the app or runs a test ([its hook](../../native/core/dart/hook/build.dart)), for a Mac, Windows, Linux, Android and iPhone. A browser gets the same code as WebAssembly ([build-core-web.mjs](../../tool/build/build-core-web.mjs)).

| Piece | What it does |
| --- | --- |
| [door.rs](../../native/core/src/door.rs) | The only way in: six C functions that carry bytes, the same for every call there is or will be. They hand out room for a request, answer it, and take the room back, wiped |
| [calls.rs](../../native/core/src/calls.rs) | The table of calls. A call is a Rust function written once, inside `calls!` |
| [wire.rs](../../native/core/src/wire.rs) | How numbers, texts, bytes, lists and records are written: little-endian, in order, with nothing between them |
| [bindings.rs](../../native/core/src/bindings.rs) | Writes [core.g.dart](../../native/core/dart/lib/src/core.g.dart), the Dart function for each call, with its types and its doc |
| [dart/lib](../../native/core/dart/lib/) | The Dart side of the door, once for a library and once for a browser |
| [Core.kt](../../android/app/src/main/kotlin/com/infamousvague/ghostmessaging/Core.kt) | The Kotlin side, for what Android does with no Flutter running |

A call is one of two kinds. One in `now` is answered at once, on the thread that asked. It is short and keeps nothing. One in `aside` goes to a thread of the core's own and answers when it is done, so it may take its time, read files and keep things. In a browser the first kind runs in the page and the second in a worker.

Both sides carry a number made from every name and type in the table, and compare it before the first call. A core of another build is an error the app stops at. There is no second implementation in Dart to fall back on, so there is nothing for the two to disagree about.

A call can fail in two ways. `CoreRefusal` is the world outside: a full disk, a file that is gone. `CoreFault` is a mistake in the core or in what it was given. It ends that call and not the app, and says only where in the source it happened, never what was being worked on.

### Adding a call

1. Write the function inside `calls!` in the module it belongs to, in `now` or `aside`, with a doc comment. New record types go in `wire!`, lists of names in `names!`.
2. Run `make core`. It writes `core.g.dart` again and runs the core's tests. They fail if the file is out of date.
3. Call it as `core.yourFunction(…)`, after `import 'package:uplink_core/uplink_core.dart' as core;`.
4. Test what it answers in Rust. Test in Dart what the app does with it.

### In a browser

A page has to fetch the core before it can ask it anything, so every app built on it does three things. Uplink does them. Uplink Admin has to as soon as it takes this package.

1. Awaits `core.open()` as it starts, before anything that signs, seals or reads a picture. On a computer or a phone this does nothing.
2. Builds the core for the web and puts `uplink_core.wasm` and `uplink_core.js` beside its page. [build-core-web.mjs](../../tool/build/build-core-web.mjs) does both, and needs `rustup target add wasm32-unknown-unknown`.
3. Lets the page run WebAssembly, with `'wasm-unsafe-eval'` in its content policy.

### Building and measuring

Install Rust with [rustup](https://rustup.rs). The crate names its toolchain, and rustup fetches it. A build for another processor or system needs its target once, from `native/core`: `rustup target add aarch64-linux-android`, for example. The hook says which one is missing.

[tool/perf/core_bench.dart](../../tool/perf/core_bench.dart) times every kind of call as the app makes it, over made-up data the size of a busy account's.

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
| What a text from a stranger is: sign-in codes, kinds, spam, scams, and which texts Android makes no notification for | Done: [strangers](../../native/core/src/strangers/), the first of the rules |
| The core learns to speak first | Next, once Matt has read the plan |
