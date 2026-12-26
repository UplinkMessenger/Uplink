/// Uplink's core, as the app asks it: each function of core.g.dart is answered in Rust, by native/core. A browser
/// has it as WebAssembly. Import it `as core`.
///
/// One that gives a `Future` is worked out on a thread of the core's own, and may touch files. Several asked at once
/// may be answered in any order. The rest are answered at once, on the thread that asked, and are short.
///
/// Any of them can throw a [CoreRefusal]; docs/development/rust-core.md says how to add one.
library;

import 'dart:typed_data';

import 'bytes.dart';
import 'door.dart';

export 'bytes.dart' show CoreFault, CoreRefusal, debugCoreInline;

part 'core.g.dart';

final _door = Door(_contract);

/// Has the core there to be asked. A browser fetches it, before the first screen; everywhere else it is part of the app.
Future<void> open() => _door.open();
