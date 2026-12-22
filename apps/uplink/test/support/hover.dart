import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glacier/glacier.dart';

/// Where the pointer's ground is over [of] (HoverGround, the one hover everything pressable has), on the screen; null
/// where there is none.
Rect? hoverGround(Finder of) {
  final here = find.descendant(of: of, matching: find.byType(HoverGround), matchRoot: true).evaluate();
  return here.map(HoverGround.shown).nonNulls.firstOrNull?.rect;
}

/// Every one there is.
List<Rect> hoverGrounds() => [for (final at in find.byType(HoverGround).evaluate().map(HoverGround.shown).nonNulls) at.rect];

/// The colour drawn at [spot].
Future<int> drawnAt(WidgetTester tester, Offset spot) async => (await tester.runAsync(() async {
  final image = await captureImage(find.byType(WidgetsApp).evaluate().single);
  final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  final at = spot * (image.width * tester.view.devicePixelRatio / tester.view.physicalSize.width);
  final ink = data.getUint32((at.dy.round() * image.width + at.dx.round()) * 4);
  image.dispose();
  return ink;
}))!;

/// The grounds of its own that [control] is painted in while it is held down; and it is let go of without a press.
Future<List<Color>> heldFills(WidgetTester tester, Finder control) async {
  final hand = await tester.startGesture(tester.getCenter(control));
  await tester.pump(const Duration(milliseconds: 200));
  await tester.pump(const Duration(milliseconds: 200));
  final found = fills(control);
  await hand.cancel();
  await tester.pump(const Duration(milliseconds: 200));
  return found;
}

List<Color> fills(Finder control) => [
      for (final e in find.descendant(of: control, matching: find.byType(DecoratedBox)).evaluate())
        if ((e.widget as DecoratedBox).decoration case BoxDecoration(:final color?)) color,
    ];
