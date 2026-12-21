// The app's sounds in a browser (lib/web/page_sound_web.dart, GMFB-168). Run in one:
//   flutter test --platform chrome test/browser/page_sound_browser_test.dart
// (on a computer it is passed over: it needs a page's Web Audio).
@TestOn('browser')
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/web/page_sound_web.dart';

/// A WAV of [ms] milliseconds of quiet: 16-bit, one channel, 44,100 a second, as the app's own are.
Uint8List _wav(int ms) {
  final n = 44100 * ms ~/ 1000, d = ByteData(44 + n * 2);
  void text(int at, String s) {
    for (var i = 0; i < s.length; i++) {
      d.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  d.setUint32(4, 36 + n * 2, Endian.little);
  text(8, 'WAVEfmt ');
  d
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, 44100, Endian.little)
    ..setUint32(28, 88200, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  text(36, 'data');
  d.setUint32(40, n * 2, Endian.little);
  return d.buffer.asUint8List();
}

Future<void> _rest(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

/// Whether this browser lets a page sound without a press in it: a test's Chrome mostly doesn't, and the sounds that
/// need one are then passed over.
Future<bool> _lets() async {
  final p = PageSound();
  await p.play(_wav(50), loop: false);
  return p.running;
}

void main() {
  test('where the browser won\'t let the page sound yet, a sound is dropped at once and not kept for later', () async {
    if (await _lets()) return markTestSkipped('this browser lets a page sound without a press');
    final p = PageSound()..ready();
    final wav = _wav(300), kept = Uint8List.fromList(wav);
    final asked = DateTime.now();
    await p.play(wav, loop: false);
    await p.play(wav, loop: true);
    expect(DateTime.now().difference(asked), lessThan(const Duration(seconds: 3)), reason: 'not waiting on a press');
    expect(p.running, isFalse);
    expect(wav, kept);
    p.stop();
  });

  test('a sound plays and the player sleeps after it; the bytes are still the caller\'s', () async {
    if (!await _lets()) return markTestSkipped('this browser wants a press first');
    final p = PageSound();
    final wav = _wav(300), kept = Uint8List.fromList(wav);
    await p.play(wav, loop: false);
    expect(p.running, isTrue, reason: 'playing');
    expect(wav, kept, reason: 'not taken by the browser: played again next time');
    await p.play(wav, loop: false);
    await _rest(900);
    expect(p.running, isFalse, reason: 'nothing plays, so no speaker is held');
  });

  test('previews play once and can be stopped early', () async {
    if (!await _lets()) return markTestSkipped('this browser wants a press first');
    final p = PageSound();
    await p.play(_wav(100), loop: false, preview: true);
    await _rest(500);
    expect(p.running, isFalse);
    await p.play(_wav(3000), loop: false, preview: true);
    expect(p.running, isTrue);
    p.stop();
    await _rest(300);
    expect(p.running, isFalse);
  });

  test('a ring goes on until it is stopped, and one stopped before it began never begins', () async {
    if (!await _lets()) return markTestSkipped('this browser wants a press first');
    final p = PageSound();
    await p.play(_wav(100), loop: true);
    await _rest(500);
    expect(p.running, isTrue, reason: 'over and over');
    p.stop();
    await _rest(300);
    expect(p.running, isFalse);

    final starting = p.play(_wav(100), loop: true);
    p.stop();
    await starting;
    await _rest(300);
    expect(p.running, isFalse);
  });
}
