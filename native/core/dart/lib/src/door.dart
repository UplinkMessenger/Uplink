/// The way into the core: its library, or in a browser its WebAssembly.
library;

export 'door_io.dart' if (dart.library.js_interop) 'door_web.dart';
