import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/picture_light.dart';
import 'package:ghost_messaging/ui/picture_overlay.dart';

import 'support/list_harness.dart';

// A photo opened large lights the dark round it with its own colours (lib/ui/picture_light.dart).

/// A photo [w] by [h], red on its left half and blue on its right, as a PNG.
Future<Uint8List> _photo(int w, int h) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder)
    ..drawRect(Rect.fromLTWH(0, 0, w / 2, h * 1.0), Paint()..color = const Color(0xffd02020))
    ..drawRect(Rect.fromLTWH(w / 2, 0, w / 2, h * 1.0), Paint()..color = const Color(0xff2030d0));
  final image = await recorder.endRecording().toImage(w, h);
  return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

void main() {
  testWidgets('the light is small, has the shape of the photo, and is its colours on each side', (tester) async {
    await tester.runAsync(() async {
      final light = (await PictureLight.make(bytes: await _photo(1600, 800)))!;
      expect((light.width, light.height), (96 + 112, 48 + 112), reason: 'as wide to tall as the photo, with room round it, whatever its size');
      final dots = (await light.toByteData())!;
      ({int r, int b, int a}) at(int x, int y) => (r: dots.getUint8((y * light.width + x) * 4), b: dots.getUint8((y * light.width + x) * 4 + 2), a: dots.getUint8((y * light.width + x) * 4 + 3));
      final left = at(40, light.height ~/ 2), right = at(light.width - 40, light.height ~/ 2);
      expect(left.a, greaterThan(20), reason: 'it goes past the photo');
      expect(left.r, greaterThan(left.b * 2));
      expect(right.b, greaterThan(right.r * 2));
      expect(at(0, 0).a, lessThan(6), reason: 'and out to nothing');
      light.dispose();
      expect(await PictureLight.make(bytes: Uint8List.fromList([1, 2, 3])), isNull, reason: 'what is no picture gives none');
      expect(await PictureLight.make(path: '${Directory.systemTemp.path}/not-there.png'), isNull);
    });
  });

  Future<void> open(WidgetTester tester, {bool still = false, String chrome = '', Size size = const Size(1100, 760)}) async {
    final bytes = (await tester.runAsync(() => _photo(600, 800)))!;
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, MediaQuery(
      data: MediaQueryData(size: size, disableAnimations: still),
      child: Builder(builder: (context) => GestureDetector(key: const ValueKey('open'), behavior: HitTestBehavior.opaque, onTap: () => showPictureOverlay(context, bytes: bytes), child: const SizedBox.expand())),
    ), AppState(), size: size, platform: 'desktop');
    await tester.tap(find.byKey(const ValueKey('open')));
    await tester.pump();
    for (var i = 0; i < 40 && find.byKey(const ValueKey('picture-light')).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 1));
    }
  }

  testWidgets('it comes up behind the photo, as large as the photo, and then nothing runs', (tester) async {
    await open(tester);
    final light = find.byKey(const ValueKey('picture-light'));
    expect(light, findsOneWidget);
    expect(tester.binding.hasScheduledFrame, isTrue, reason: 'it is coming up');
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(milliseconds: 20));
    expect(tester.binding.hasScheduledFrame, isFalse, reason: 'and stays without a frame drawn for it');
    final photo = find.descendant(of: find.byKey(const ValueKey('picture-overlay')), matching: find.byType(RawImage));
    expect(tester.getRect(light), tester.getRect(photo), reason: 'drawn from the photo\'s own edges');
    expect(tester.getRect(photo).top, 56, reason: 'and the window leaves it room');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(light, findsNothing);
  });

  testWidgets('a phone\'s screen is all photo', (tester) async {
    await open(tester, size: const Size(390, 520));
    final photo = find.descendant(of: find.byKey(const ValueKey('picture-overlay')), matching: find.byType(RawImage));
    await tester.pump(const Duration(milliseconds: 700));
    expect(tester.getRect(photo).width, 390);
  });
}
