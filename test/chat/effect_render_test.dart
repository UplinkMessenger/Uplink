// Draws single frames of every screen effect (lib/chat/effects.dart) and looks at the pixels: each can be seen, fades out,
// and leaves the newest message clear. test/chat/effects_test.dart has what sets an effect off.

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/chat/effects.dart';

const size = Size(216, 384);

Future<Uint8List> _frame(ScreenEffect effect, double t, {int seed = 13, EffectSprites? sprites, String words = ''}) async {
  final animation = AlwaysStoppedAnimation<double>(t);
  final painter = EffectPainter(effect, animation, seed, sprites: sprites, text: words);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final before = canvas.getSaveCount();
  painter.paint(canvas, size);
  expect(canvas.getSaveCount(), before, reason: effect.name);
  final picture = recorder.endRecording();
  final image = await picture.toImage(size.width.toInt(), size.height.toInt());
  try {
    return (await image.toByteData())!.buffer.asUint8List();
  } finally {
    image.dispose();
    picture.dispose();
  }
}

int _alpha(Uint8List pixels) {
  var sum = 0;
  for (var i = 3; i < pixels.length; i += 4) {
    sum += pixels[i];
  }
  return sum;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('the procedural fallback for every effect is visible and fades away', () async {
    for (final effect in ScreenEffect.values) {
      final middle = await _frame(effect, 0.45);
      expect(_alpha(middle), greaterThan(0), reason: effect.name);
      final end = await _frame(effect, 1);
      expect(_alpha(end), 0, reason: effect.name);
    }
  });
  test('seeded confetti is deterministic, and a new play has its own pattern', () async {
    final first = await _frame(ScreenEffect.confetti, 0.53);
    expect(await _frame(ScreenEffect.confetti, 0.53), orderedEquals(first));
    expect(await _frame(ScreenEffect.confetti, 0.53, seed: 23), isNot(orderedEquals(first)));
  });
  test('echo uses the first 28 graphemes and flattens line breaks', () async {
    final a = await _frame(ScreenEffect.echo, 0.52, words: 'Hello\n${'🙂' * 22}first');
    final b = await _frame(ScreenEffect.echo, 0.52, words: 'Hello ${'🙂' * 22}second');
    expect(_alpha(a), greaterThan(0));
    expect(a, orderedEquals(b));
  });
  test('spotlight leaves the newest message unobscured', () async {
    final frame = await _frame(ScreenEffect.spotlight, 0.1);
    final w = size.width.toInt();
    expect(frame[3], greaterThan(0));
    expect(frame[((size.height * 0.78).round() * w + w ~/ 2) * 4 + 3], 0);
  });
  test('bundled characters and props render on top of their light effects', () async {
    for (final effect in ScreenEffect.values) {
      final sprites = await EffectSprites.of(effect);
      expect(sprites, isNotNull, reason: effect.name);
      expect(identical(sprites, await EffectSprites.of(effect)), isTrue);
      final frame = await _frame(effect, 0.48, sprites: sprites);
      expect(_alpha(frame), greaterThan(0), reason: effect.name);
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets('only the newest play appears, fades out and respects reduced motion', (tester) async {
    final key = GlobalKey<EffectLayerState>();
    Widget screen(bool reduced) => MediaQuery(
      data: MediaQueryData(disableAnimations: reduced),
      child: EffectLayer(key: key, style: const TextStyle(fontSize: 16)),
    );
    final layer = find.byWidgetPredicate((w) => w is CustomPaint && w.painter is EffectPainter);
    await tester.pumpWidget(screen(false));
    expect(layer, findsNothing);
    // Decoding and the completion callbacks live on the real event loop.
    // Join both in-flight loads before advancing the fake animation clock.
    await tester.runAsync(() async {
      key.currentState!
        ..play(ScreenEffect.confetti)
        ..play(ScreenEffect.balloons);
      await Future.wait([EffectSprites.of(ScreenEffect.confetti), EffectSprites.of(ScreenEffect.balloons)]);
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(layer, findsOneWidget);
    expect((tester.widget<CustomPaint>(layer).painter! as EffectPainter).effect, ScreenEffect.balloons);
    await tester.pump(effectDuration(ScreenEffect.balloons));
    // The ticker's completion runs in the same zone that started playback.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(layer, findsNothing);
    await tester.pumpWidget(screen(true));
    await tester.runAsync(() async {
      key.currentState!.play(ScreenEffect.confetti);
      await EffectSprites.of(ScreenEffect.confetti);
    });
    await tester.pump();
    expect(layer, findsNothing);
  });
}
