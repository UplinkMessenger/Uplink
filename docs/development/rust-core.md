# One Rust core under every screen

**Status: draft, being worked on.** This page is the plan for moving what Uplink knows and does out of Dart into one Rust library, so that Flutter only draws and animates. The table at the end says how far it is.

## Why

- **Speed.** Work that holds up the screen, or keeps a computer's processor busy, leaves Dart.
- **More than one face.** A command line, a native Mac app or a widget could sit on the same core, because nothing in the core knows Flutter is there.
- **Less code.** Today the same thing is often written two to four times: in Dart, in Rust, in Kotlin or Swift, and again for the browser. Each move ends with the old copies deleted.

## Where things stand

Counted on main at `b8ed1e536` (0.16.6).

| | |
| --- | ---: |
| Dart in `lib/` | 1,038 files, 379,406 lines |
| Of it, outside `lib/ui/` | 637 files, 204,168 lines |
| Of that, files that import no widgets and could run without a screen | 538 files, 163,255 lines |
| Files that can all reach one another through imports | 670 files, 294,395 lines |
| Global objects reached as `X.instance` | 124, used 4,668 times |

Rust is already in the app, as separate pieces that share nothing:

| Crate | What it does | How Dart calls it | How it is built |
| --- | --- | --- | --- |
| `native/uplink_compute` | Search, history pages, pictures, file sealing, recordings | 19 `@Native` functions with hand-packed buffers | `hook/build.dart` |
| `native/p2p` | Direct links, Tor, the VPN, post-quantum keys | `DynamicLibrary.open` and a C header | `tool/build/build-p2p.sh` |
| `native/uplink-update` | Which parts of an update are already here | `DynamicLibrary.open`, and JNI on Android | `tool/build/build-update.sh` |
| `native/voicefx/deepfilter` | Noise removal | Through C, linked into `voicefx` | With `voicefx` |

A fifth, `uplink-core`, is in the [SDK's repository](https://github.com/UplinkMessenger/sdk). It speaks the relay's protocol for spaces and is what the SDK's other languages are held to. The app does not use it: it has its own Dart for the same packets.

## How far this is

| Step | State |
| --- | --- |
| Read every part of the app and list what should move, with what it costs today | Working |
| Measure the heaviest paths in Dart and in Rust | Next |
| Design the core: its parts, its one interface, threads, storage, the browser | Next |
| Have the design attacked, and mend it | Next |
| Build the first pieces, deleting what they replace | Next |
