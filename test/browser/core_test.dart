// The core as a browser has it: a copy in the page and another in a worker (native/core/dart/lib/src/door_web.dart). What each call
// answers is for native/core's own tests and the app's; here is that both ways in work, and mend after a fault.
@TestOn('browser')
library;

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
    final row = {'i': 9007199254740991, 't': -1735000000000, 'o': true, 'b': '日本', 's': ''};
    final page = core.historyPage(page: utf8.encode(jsonEncode([row])), inflated: 0, take: 9).rows.single;
    expect((page.id, page.at, page.out, page.body), (9007199254740991, -1735000000000, true, '日本'));
  });

  test('a fault in the page is told, and the next is answered', () {
    for (var i = 0; i < 3; i++) {
      expect(() => core.historyPage(page: Uint8List(9), inflated: 0, take: 1), throwsA(isA<core.CoreFault>()));
      expect(core.sha256(Uint8List(0)), startsWith('e3b0c442'));
    }
  });

  test('the worker answers each with its own, and keeps what it is told to', () async {
    Uint8List square(int side) => Uint8List.fromList([for (var i = 0; i < side * side; i++) ...[i, i >> 8, side, 255]]);
    final made = await Future.wait([for (var side = 8; side < 40; side++) core.jpegWhole(rgba: square(side), width: side, height: side, quality: 80)]);
    // Its height and width, in a JPEG's frame header.
    int across(Uint8List jpeg) {
      final at = [for (var i = 0; i < jpeg.length - 1; i++) if (jpeg[i] == 0xff && jpeg[i + 1] == 0xc0) i].first;
      return ByteData.sublistView(jpeg).getUint16(at + 7);
    }

    expect([for (final jpeg in made) across(jpeg!)], [for (var side = 8; side < 40; side++) side]);

    final search = await core.searchOpen();
    await core.searchClose(search);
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
