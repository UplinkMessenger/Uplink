// Puts a computer's update together and checksums files in Rust. In a browser there is nothing to update.
export 'update_native_io.dart' if (dart.library.js_interop) 'update_native_web.dart';
