import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/account_crypto.dart';
import 'package:uplink_crypto/packet.dart';

/// What the audit of 2026-12-11 found and had changed, held so it stays changed.
void main() {
  test('verifyOnce never answers yes for a signature or a key of the wrong length (L1)', () {
    final k = NetKeys.generate();
    for (var n = 0;; n++) {
      final msg = utf8.encode('grant admin to bob #$n');
      final sig = NetCrypto.sign(k, msg);
      final z = sig.indexOf(0);
      if (z <= 0 || z >= 63) continue;
      expect(NetCrypto.verifyOnce(k.public, msg, sig), isTrue);
      // The same remembered name, cut at the signature's zero byte: a shorter signature over a longer message.
      expect(NetCrypto.verifyOnce(k.public, [...sig.sublist(z + 1), 0, ...msg], sig.sublist(0, z)), isFalse);
      break;
    }
  });

  test('unhex takes hex digits only (L4)', () {
    expect(NetCrypto.unhex('0aFf'), [10, 255]);
    for (final s in ['-f', '+f', ' f', 'f ', '0x', 'zz']) {
      expect(() => NetCrypto.unhex(s), throwsFormatException, reason: s);
    }
  });

  test('Argon2 settings cheaper than an account is made with are not taken (L3)', () async {
    final weak = {'v': 1, 'k': 'argon2id', 'm': 8192, 't': 1, 'p': 1, 's': base64Encode(Uint8List(16))};
    expect(await PasswordKey.forKdf(weak, 'hunter2'), isNull);
    expect(await PasswordKey.forKdf({...weak, 'm': AccountCrypto.argonMemoryKiB}, 'hunter2'), isNull, reason: 'one pass');
    expect(await PasswordKey.forKdf({...weak, 't': AccountCrypto.argonPasses}, 'hunter2'), isNull, reason: '8 MiB');
  });

  group('a packet sealed for one direction (M1)', () {
    final a = NetKeys.generate(), b = NetKeys.generate();
    final key = NetCrypto.netKey(NetCrypto.conversationKey(a, b.public)!);
    final clear = utf8.encode('hello');

    test('the old seal opens at the end that made it: what a relay could hand back', () {
      expect(NetCrypto.open(key, NetCrypto.seal(key, clear)), clear);
    });

    test('only the other end opens it', () {
      final sealed = NetCrypto.sealFrom(key, clear, from: a.id, to: b.id);
      expect(NetCrypto.openFrom(key, sealed, from: a.id, to: b.id), clear);
      expect(NetCrypto.openFrom(key, sealed, from: b.id, to: a.id), isNull, reason: 'handed back to its sender as the other\'s');
      expect(NetCrypto.open(key, sealed), isNull, reason: 'nor as an old-sealed one');
      expect(NetCrypto.openFrom(key, NetCrypto.seal(key, clear), from: a.id, to: b.id), isNull);
      expect(() => NetCrypto.sealFrom(key, clear, from: a.id, to: a.id), throwsArgumentError);
    });

    test('its packet says so, whole and in parts, and a forward-secret packet\'s flag 8 is still passed on', () {
      final p = Packet.parse(Packet.wrap(from: a.id, sealed: true, directed: true, payload: List.filled(400, 1)))!;
      expect((p.sealed, p.fs, p.directed, p.passed), (true, false, true, false));
      expect([for (final x in Packet.split(Packet.wrap(from: a.id, sealed: true, directed: true, payload: List.filled(400, 1)), 133)!) Packet.parse(x)!.directed], everyElement(isTrue));
      final f = Packet.parse(Packet.wrap(from: a.id, sealed: true, fs: true, passed: true, payload: [1]))!;
      expect((f.fs, f.passed, f.directed), (true, true, false));
      expect(Packet.parse(Packet.wrap(from: a.id, sealed: true, payload: [1]))!.directed, isFalse);
    });
  });
}
