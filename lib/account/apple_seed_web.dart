// The browser's half of lib/account/apple_seed.dart: no CommonCrypto, so the caller works the seed out in Dart.
import 'dart:typed_data';

Uint8List? macAccountSeed(List<String> words) => null;
