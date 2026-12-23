// Use the same native asset as search while rolling out these operations
// independently. Browser builds never import FFI.
export 'native_compute_io.dart' if (dart.library.js_interop) 'native_compute_web.dart';
