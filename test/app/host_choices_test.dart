// Answers recorded before moving these decisions out of the host.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app/bubble.dart';
import 'package:ghost_messaging/app/finding.dart';
import 'package:ghost_messaging/app/sounds.dart';
import 'package:ghost_messaging/changelog.dart';
import 'package:ghost_messaging/standalone/bookkeeping.dart';
import 'package:ghost_messaging/standalone/welcome.dart';

void main() {
  test('kept versions ignore builds and pad shorter numbers with zero', () {
    expect(laterVersion('0.16.6+346', '0.16.6'), false);
    expect(laterVersion('0.16.6', '0.16.6.0'), false);
    expect(laterVersion('1.bad.5', '1.0'), false);
    expect(laterVersion('0.0', ''), true);
    expect(laterVersion('0.0x10.6', '0.15.6'), true);
    expect(notesSince('0.16.2', '0.16.5+2', most: 2).map((r) => r.version), ['0.16.5', '0.16.4']);
  });

  test('a bubble may open a bridge but never the list', () {
    expect(bubbleThread([]), isNull);
    expect(bubbleThread(['  -1 ']), isNull);
    expect(bubbleThread(['-42', '5']), -42);
    expect(bubbleThread(['n/a']), isNull);
    expect(bubbleThread(['0x12']), 18);
    expect(wordsOf('  Petals\u00a0in\tthe\nRAIN\uFEFF💡 '), ['petals', 'in', 'the', 'rain', '💡']);
  });

  test('an odd sized WAV chunk is padded, both channels round away from zero', () {
    final wav = Uint8List(55);
    final bytes = ByteData.sublistView(wav);
    bytes.setUint32(16, 13, Endian.little);
    bytes.setUint32(28, 8000, Endian.little);
    bytes.setUint32(34, 0x64617461);
    bytes.setUint32(38, 12, Endian.little);
    bytes.setInt16(42, -32767, Endian.little);
    bytes.setInt16(44, 32767, Endian.little);
    bytes.setInt16(52, 256, Endian.little);
    wav[54] = 1; // Beyond the declared twelve bytes of data.
    expect(Sounds.duration(wav).inMicroseconds, 1500);
    final scaled = Sounds.scaled(wav, .5);
    expect(scaled.sublist(42, 46), [0, 192, 0, 64]);
    expect(scaled.sublist(52, 54), [128, 0]);
    expect(scaled.last, 1);
    expect(Sounds.scaled(wav, 1), same(wav));
    expect(() => Sounds.scaled(wav.sublist(0, 48), .5), throwsFormatException);
  });

  test('a patch has to name this record and carry string choices', () {
    const text = '{"base":"abc","changes":{"voice_read":"1","fs_seen":"2","number":3}}';
    expect(Bookkeeping.read(text, 'abc', Bookkeeping.mark), {'voice_read':'1'});
    expect(Bookkeeping.read(text, 'xyz'), isNull);
    expect(Bookkeeping.read('[]', 'abc'), isNull);
  });

  test('referral answers distinguish an unavailable relay from an accepted code', () async {
    expect(await sendSignupReferral('  ', (_) async => fail('empty')), isNull);
    expect((await sendSignupReferral(' abc ', (c) async => {'claimed': c == 'abc'}))?.ok, true);
    expect((await sendSignupReferral('abc', (_) async => {'claimed': true, 'off': true}))?.ok, false);
    expect((await sendSignupReferral('abc', (_) async => throw StateError('offline')))?.ok, false);
  });
}
