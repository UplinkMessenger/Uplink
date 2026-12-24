// The checksum kept with a sealed upload (lib/files/files_api.dart) covers exactly the bytes being sent. An upload that
// resumes part way gets a new one.

import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/files/files_api.dart';
import 'package:uplink_crypto/file_seal.dart';

void main() {
  test('the cached hash signs exactly the sealed batch and never its resumed suffix', () async {
    final plain = Uint8List(4 << 20);
    final run = SealRun(key: Uint8List(32), prefix: Uint8List(8), fileId: 'a' * 32, size: plain.length, first: 0, plain: plain);
    final body = await UploadBody.prepare(run);
    expect(body.bytes.length, greaterThan(plain.length));
    expect(identical(body.skipping(0), body), isTrue);
    expect(() => body.bytes[0] = 1, throwsUnsupportedError);
    final sealed = FileSeal.sealRun(run);
    for (final skip in [0, 17, 262160, sealed.length - 3]) {
      final part = body.skipping(skip);
      final expected = Uint8List.sublistView(sealed, skip);
      expect(await part.checksum, sha256.convert(expected).toString());
    }
  }, skip: !useNativeCompute);
}
