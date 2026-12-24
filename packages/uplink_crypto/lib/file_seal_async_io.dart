import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

import 'aside.dart';
import 'crypto.dart';
import 'fast_gcm.dart';
import 'file_seal.dart';

/// FileSeal on another isolate (packages/uplink_crypto/lib/file_seal_async.dart): the app's own way.
class SealAsync {
  SealAsync._();

  static Future<Uint8List> sealRun(SealRun run) => runAside(() => FileSeal.sealRun(run));
  static Future<Uint8List?> openRun(OpenRun run) => runAside(() => FileSeal.openRun(run));

  /// What a browser does beside its page (file_seal_async_web.dart), in place: only a test of a browser's way asks it here.
  static Future<List<Uint8List?>> openEach(List<GcmBox?> boxes) async => [for (final b in boxes) b == null ? null : FastGcm(b.key).open(b.nonce, b.aad, b.sealed)];
  static Future<Uint8List> sha256(Uint8List bytes) => runAside(() => Uint8List.fromList(crypto.sha256.convert(bytes).bytes));
}
