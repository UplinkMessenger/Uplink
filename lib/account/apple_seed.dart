/// The Mac account reader can use CommonCrypto without a platform channel.
/// Other platforms and older runtimes use AccountCrypto.seedOf unchanged.
library;

export 'apple_seed_io.dart' if (dart.library.js_interop) 'apple_seed_web.dart';
