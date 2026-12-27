import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_crypto/crypto.dart';

/// NetCrypto's hashes held to the published answers, and what is taken for bytes.
void main() {
  test('SHA-256: the published answers', () {
    for (final (text, answer) in [
      ('', 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855'),
      ('abc', 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'),
      ('abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq', '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1'),
      ('a' * 1000000, 'cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0'),
    ]) {
      expect(NetCrypto.hex(NetCrypto.sha256(ascii.encode(text))), answer);
    }
  });

  test('HMAC-SHA-256: RFC 4231\'s answers, a key longer than a block among them', () {
    List<int> of(int byte, int n) => List.filled(n, byte);
    for (final (key, data, answer) in [
      (of(0x0b, 20), ascii.encode('Hi There'), 'b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7'),
      (ascii.encode('Jefe'), ascii.encode('what do ya want for nothing?'), '5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843'),
      (of(0xaa, 20), of(0xdd, 50), '773ea91e36800e46854db8ebd09181a72959098b3ef8c122d9635514ced565fe'),
      ([for (var i = 1; i <= 25; i++) i], of(0xcd, 50), '82558a389a443c0ea4cc819899f2083a85f0faa3e578f8077a2e3ff46729665b'),
      (of(0xaa, 131), ascii.encode('Test Using Larger Than Block-Size Key - Hash Key First'), '60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54'),
      (
        of(0xaa, 131),
        ascii.encode('This is a test using a larger than block-size key and a larger than block-size data. The key needs to be hashed before being used by the HMAC algorithm.'),
        '9b09ffa71b942fcb27635fbcd5b0e944bfdc63644f0713938a7f51535c3a35e2',
      ),
    ]) {
      expect(NetCrypto.hex(NetCrypto.hmac(key, data)), answer);
    }
  });

  test('a plain list, a view into a longer one, and numbers no byte holds are read alike', () {
    final data = Uint8List.fromList([for (var i = 0; i < 300; i++) i * 7]), within = Uint8List(400)..setRange(50, 350, data);
    expect(NetCrypto.sha256(data.toList()), NetCrypto.sha256(data));
    expect(NetCrypto.sha256(Uint8List.sublistView(within, 50, 350)), NetCrypto.sha256(data));
    expect(NetCrypto.sha256([256, -1, 1000, 7]), NetCrypto.sha256([0, 255, 232, 7]));
    expect(NetCrypto.hmac([300, -2], [256, -1]), NetCrypto.hmac([44, 254], [0, 255]));
  });

  test('sealed one way it opens that way alone, and what is sealed is 28 bytes longer', () {
    const from = '00112233445566778899aabbccddeeff', to = 'ffeeddccbbaa99887766554433221100';
    final key = NetCrypto.randomBytes(32);
    for (final n in [0, 1, 15, 16, 17, 256, 1000]) {
      final clear = NetCrypto.randomBytes(n), sealed = NetCrypto.seal(key, clear), way = NetCrypto.sealFrom(key, clear, from: from, to: to);
      expect((sealed.length, way.length), (n + 28, n + 28));
      expect(NetCrypto.open(key, sealed), clear);
      expect(NetCrypto.openFrom(key, way, from: from, to: to), clear);
      expect(NetCrypto.openFrom(key, way, from: to, to: from), isNull);
      expect(NetCrypto.open(key, way), isNull);
    }
  });
}
