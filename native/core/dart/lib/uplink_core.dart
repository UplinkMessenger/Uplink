/// Uplink's core, as an app asks it: each function here is answered in Rust. A browser has the core as WebAssembly.
/// Import it `as core`.
///
/// One that gives a `Future` is worked out on a thread of the core's own, and may touch files. Several asked at once
/// may be answered in any order. The rest are answered at once, on the thread that asked, and are short.
///
/// Any of them can throw a [CoreRefusal]; docs/development/rust-core.md says how to add one.
library;

import 'dart:typed_data';

import 'src/bytes.dart';
import 'src/door.dart';

export 'src/bytes.dart' show CoreFault, CoreRefusal, debugCoreInline;

part 'src/core.g.dart';

final _door = Door(_contract);

/// Has the core there to be asked. A browser fetches it, before the first screen; everywhere else it is part of the app.
Future<void> open() => _door.open();
