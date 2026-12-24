// Turns an account's recovery words into its seed with the Mac's own CommonCrypto instead of in Dart.
// Null anywhere but a Mac: the caller then uses AccountCrypto.seedOf. A browser gets lib/account/apple_seed_web.dart.
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../platform_info.dart';
import 'package:uplink_crypto/account_crypto.dart';

typedef _Bytes = Pointer<Uint8>;
typedef _Native = Int32 Function(Uint32, _Bytes, Size, _Bytes, Size, Uint32, Uint32, _Bytes, Size);
typedef _Derive = int Function(int, _Bytes, int, _Bytes, int, int, int, _Bytes, int);

_Derive? _lookup() {
  if (!PlatformInfo.isMacOS) return null;
  try {
    return DynamicLibrary.process().lookupFunction<_Native, _Derive>('CCKeyDerivationPBKDF');
  } on ArgumentError {
    return null;
  }
}

final _derive = _lookup();

/// The same BIP-39 operation as AccountCrypto.seedOf for Uplink accounts
/// (empty passphrase). The result belongs to the caller. Only the function
/// pointer is cached. No words or seeds are retained between requests.
Uint8List? macAccountSeed(List<String> words) {
  final derive = _derive;
  if (derive == null) return null;
  assert(() {
    AccountCrypto.stretches++;
    return true;
  }());
  // CommonKeyDerivation.h
  const pbkdf2 = 2, hmacSHA512 = 5, rounds = 2048, length = 64;
  const salt = 'mnemonic';
  final input = utf8.encode(words.join(' '));
  final size = input.length + salt.length + length;
  final buffer = calloc<Uint8>(size);
  final bytes = buffer.asTypedList(size);
  try {
    bytes.setAll(0, input);
    bytes.setAll(input.length, salt.codeUnits);
    final saltAt = buffer + input.length;
    final output = saltAt + salt.length;
    final status = derive(pbkdf2, buffer, input.length, saltAt, salt.length, hmacSHA512, rounds, output, length);
    if (status != 0) return null;
    return Uint8List.fromList(output.asTypedList(length));
  } finally {
    input.fillRange(0, input.length, 0);
    bytes.fillRange(0, size, 0);
    calloc.free(buffer);
  }
}
