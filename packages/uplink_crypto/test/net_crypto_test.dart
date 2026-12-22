import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';
import 'package:test/test.dart';
import 'package:uplink_crypto/crypto.dart';

/// NetCrypto's quicker parts held to what they replaced (the sixth performance audit): its hashes to pointycastle's and to
/// published answers, and what it seals to pointycastle's GCM.
void main() {
  final random = Random(20261221);
  Uint8List bytes(int n) => Uint8List.fromList([for (var i = 0; i < n; i++) random.nextInt(256)]);
  // The two as they were until 2026-12-21.
  Uint8List sha(List<int> data) => SHA256Digest().process(Uint8List.fromList(data));
  Uint8List mac(List<int> key, List<int> data) => (HMac(SHA256Digest(), 64)..init(KeyParameter(Uint8List.fromList(key)))).process(Uint8List.fromList(data));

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

  test('both are pointycastle\'s for every length round a block\'s edges, and for hundreds more', () {
    for (final n in [for (var i = 0; i <= 200; i++) i, for (var i = 0; i < 200; i++) random.nextInt(5001)]) {
      final data = bytes(n), key = bytes(n < 200 ? n : random.nextInt(200));
      final hash = NetCrypto.sha256(data);
      expect(hash, sha(data), reason: '$n bytes');
      expect(NetCrypto.hmac(key, data), mac(key, data), reason: '$n bytes, a key of ${key.length}');
      // A list of its own, as long as what is in it.
      expect(hash.buffer.lengthInBytes, 32);
      expect(hash.offsetInBytes, 0);
    }
    // A plain list, a view into a longer one, and numbers no byte holds: all read as they were.
    final data = bytes(300), within = Uint8List(400)..setRange(50, 350, data);
    expect(NetCrypto.sha256(data.toList()), sha(data));
    expect(NetCrypto.sha256(Uint8List.sublistView(within, 50, 350)), sha(data));
    expect(NetCrypto.sha256([256, -1, 1000, 7]), sha([256, -1, 1000, 7]));
    expect(NetCrypto.hmac([300, -2], [256, -1]), mac([300, -2], [256, -1]));
    expect(NetCrypto.hmac(List.filled(70, 300), data), mac(List.filled(70, 300), data));
  });

  test('what is sealed is the nonce, then pointycastle\'s bytes, in a list of its own', () {
    Uint8List pc(List<int> key, Uint8List nonce, List<int> aad, List<int> clear) =>
        (GCMBlockCipher(AESEngine())..init(true, AEADParameters(KeyParameter(Uint8List.fromList(key)), 128, nonce, Uint8List.fromList(aad)))).process(Uint8List.fromList(clear));
    const from = '00112233445566778899aabbccddeeff', to = 'ffeeddccbbaa99887766554433221100';
    for (final n in [0, 1, 15, 16, 17, 256, 1000]) {
      final key = bytes(32), clear = bytes(n);
      final sealed = NetCrypto.seal(key, clear);
      expect(sealed, hasLength(12 + n + 16));
      expect(sealed.buffer.lengthInBytes, 12 + n + 16);
      expect(sealed.sublist(12), pc(key, sealed.sublist(0, 12), ascii.encode('ghost-net-v1'), clear));
      expect(NetCrypto.open(key, sealed), clear);
      final way = NetCrypto.sealFrom(key, clear, from: from, to: to);
      expect(way, hasLength(12 + n + 16));
      expect(way.buffer.lengthInBytes, 12 + n + 16);
      expect(way.sublist(12), pc(NetCrypto.directedKey(key, from: from, to: to), way.sublist(0, 12), [...ascii.encode('ghost-net-v2'), ...NetCrypto.unhex(from), ...NetCrypto.unhex(to)], clear));
      expect(NetCrypto.openFrom(key, way, from: from, to: to), clear);
      expect(NetCrypto.openFrom(key, way, from: to, to: from), isNull);
    }
  });
}
