// The matcher the command palette hands to the UI kit's own list: Rust on a device, the kit's Dart one in a browser.
export 'classic_io.dart' if (dart.library.js_interop) 'classic_web.dart';
