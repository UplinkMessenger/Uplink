// The core as a browser has it: a copy in the page and another in a worker (native/core/dart/lib/src/door_web.dart). What each call
// answers is for native/core's own tests and the app's; here is that both ways in work, and mend after a fault.
@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_core/uplink_core.dart' as core;

void main() {
  setUpAll(() => core.debugCoreInline = false);

  test('the page is answered at once, with texts and numbers as they were', () {
    // A browser has no whole numbers of 64 bits: each half is written and read by itself.
    const times = [5, -9007199254740991, 9007199254740991, 0, -1, 4294967296, -4294967297];
    expect(core.oldestFirst(times), [1, 6, 4, 3, 0, 5, 2]);
    for (final said in ['', 'plain, then é and 🚀', '🚀' * 200000]) {
      final [[piece]] = core.recapPieces([(text: said, room: 1 << 20)]);
      expect((piece.text, piece.letters), (said, said.length));
    }
    final begun = core.checksumOf(bytes: Uint8List(1), last: false);
    final sum = core.checksumOf(after: (sha: null, read: 9007199254740000, state: begun.state), bytes: Uint8List(991), last: true);
    expect((sum.read, sum.sha?.length), (9007199254740991, 64));
  });

  test('a fault in the page is told, and the next is answered', () {
    for (var i = 0; i < 3; i++) {
      expect(() => core.checksumOf(after: (sha: null, read: 1, state: Uint8List(1)), bytes: Uint8List(1), last: true), throwsA(isA<core.CoreFault>()));
      expect(core.sha256(Uint8List(0)).take(4), [0xe3, 0xb0, 0xc4, 0x42]);
    }
  });

  test('chance is the browser\'s own, in the page and in the worker', () async {
    final own = [for (var i = 0; i < 20; i++) core.newKey()];
    expect({for (final key in own) base64Encode(key)}, hasLength(20));
    expect(own.every(core.keyFits), isTrue);
    expect({for (var i = 0; i < 20; i++) base64Encode(core.randomBytes(16))}, hasLength(20));
    final inbox = (key: core.publicKey(own.first)!, kem: core.kemPublic(core.randomBytes(64)), about: 'someone');
    final boxes = await core.boxAll(circle: Uint8List(32), key: Uint8List(32), inboxes: [inbox, inbox]);
    expect({for (final box in boxes) base64Encode(box!.once)}, hasLength(2));
  });

  test('random byte requests can span multiple Web Crypto fills', () {
    const block = 65536;
    expect(core.randomBytes(0), isEmpty);
    expect(core.randomBytes(block), hasLength(block));
    final bytes = core.randomBytes(2 * block + 32);
    expect(bytes, hasLength(2 * block + 32));
    for (final start in [0, block, 2 * block]) {
      expect(bytes.sublist(start, start + 32), isNot(everyElement(0)));
    }
  });

  // The account's own settings; the rest of native/core/vectors/argon2id.json is held in native/core/src/crypto/stretch.rs.
  test('a password is stretched in the worker, twice over, and the page goes on meanwhile', () async {
    var turns = 0;
    final page = Timer.periodic(Duration.zero, (_) => turns++);
    for (var i = 0; i < 2; i++) {
      final key = await core.argon2id(password: utf8.encode('correct horse battery'), salt: Uint8List.fromList([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15]), memory: 65536, passes: 3, lanes: 1);
      expect(key.take(8), [144, 75, 66, 73, 45, 160, 64, 49]);
    }
    page.cancel();
    expect(turns, greaterThan(10));
  });

  test('the worker answers each with its own', () async {
    Uint8List square(int side) => Uint8List.fromList([for (var i = 0; i < side * side; i++) ...[i, i >> 8, side, 255]]);
    final made = await Future.wait([for (var side = 8; side < 40; side++) core.jpegWhole(rgba: square(side), width: side, height: side, quality: 80)]);
    // Its height and width, in a JPEG's frame header.
    int across(Uint8List jpeg) {
      final at = [for (var i = 0; i < jpeg.length - 1; i++) if (jpeg[i] == 0xff && jpeg[i + 1] == 0xc0) i].first;
      return ByteData.sublistView(jpeg).getUint16(at + 7);
    }

    expect([for (final jpeg in made) across(jpeg!)], [for (var side = 8; side < 40; side++) side]);
  });

  test('a fault in the worker is the one call\'s', () async {
    final asked = [
      core.profileSizes(Uint8List(16), 2),
      core.jpegWhole(rgba: Uint8List(3), width: 5, height: 5, quality: 80),
      core.profileSizes(Uint8List(16), 2),
    ].map((one) => one.then<Object?>((it) => it, onError: (Object e) => e));
    final [before, fault, after] = await Future.wait(asked);
    expect(before, isNot(isA<Error>()));
    expect(after, isNot(isA<Error>()));
    expect(fault, isA<core.CoreFault>());
  });
}
