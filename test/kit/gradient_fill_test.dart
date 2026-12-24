import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/kit/gradient_fill.dart';

import '../support/gradient_shapes.dart';

/// Shapes filled with a gradient in one go (lib/kit/gradient_fill.dart): the picture is the one Flutter's own way
/// draws, to the value of every pixel inside the shape and out of it. Only the smoothing of an edge may differ, by what
/// the renderer of a test (which smooths in coarse steps) makes of a hundredth of a pixel.
const _size = Size(96, 72);
const _box = Rect.fromLTWH(8, 6, 80, 60);
const _across = LinearGradient(begin: AlignmentDirectional.topStart, end: AlignmentDirectional.bottomEnd, colors: [Color(0xFF0C2737), Color(0xFF11CAAE), Color(0xFFFFCAFF)]);
const _glow = RadialGradient(colors: [Color(0xE6FFC86F), Color(0x50FFC86F), Color(0x00FFC86F)], stops: [0, .45, 1]);

Future<Uint8List> _drawn(WidgetTester tester, void Function(Canvas) paint) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..scale(2);
  canvas.drawRect(Offset.zero & _size, Paint()..color = const Color(0xFF16161C));
  paint(canvas);
  final picture = recorder.endRecording();
  return (await tester.runAsync(() async {
    final image = await picture.toImage(_size.width.toInt() * 2, _size.height.toInt() * 2);
    final bytes = (await image.toByteData())!.buffer.asUint8List();
    image.dispose();
    return bytes;
  }))!;
}

/// [poured] is the picture [asked] is, and there is something in it.
/// [under] is what lies under the shape in both, a box's shadow.
Future<void> _same(WidgetTester tester, String what, void Function(Canvas) asked, void Function(Canvas) poured, {void Function(Canvas)? under}) async {
  final a = await _drawn(tester, asked), b = await _drawn(tester, poured), bare = await _drawn(tester, under ?? (_) {});
  final wide = _size.width.toInt() * 2, high = _size.height.toInt() * 2;
  int off(Uint8List one, Uint8List other, int x, int y) {
    var most = 0;
    for (var i = (y * wide + x) * 4, end = i + 4; i < end; i++) {
      most = math.max(most, (one[i] - other[i]).abs());
    }
    return most;
  }

  bool inked(int x, int y) => off(a, bare, x, y) > 0;
  bool onEdge(int x, int y) {
    var some = false, none = false;
    for (var v = math.max(0, y - 1); v <= math.min(high - 1, y + 1); v++) {
      for (var u = math.max(0, x - 1); u <= math.min(wide - 1, x + 1); u++) {
        inked(u, v) ? some = true : none = true;
      }
    }
    return some && none;
  }

  var drawn = 0, edge = 0, most = 0;
  for (var y = 0; y < high; y++) {
    for (var x = 0; x < wide; x++) {
      if (inked(x, y)) drawn++;
      final by = off(a, b, x, y);
      if (by == 0) continue;
      expect(onEdge(x, y), isTrue, reason: '$what: pixel $x, $y is $by off, and on no edge');
      edge++;
      most = math.max(most, by);
    }
  }
  // ignore: avoid_print
  print('$what: $drawn pixels drawn, $edge on its edge smoothed otherwise, the most by $most of 255');
  expect(drawn, greaterThan(0), reason: '$what: nothing drawn');
  expect(most, lessThanOrEqualTo(48), reason: what);
}

void main() {
  // As on a Mac and on Windows, whatever this runs on.
  setUp(() => GradientShapes.hereForTest = true);
  tearDown(() => GradientShapes.hereForTest = null);

  Paint filled([Gradient gradient = _across]) => Paint()..shader = gradient.createShader(_box, textDirection: TextDirection.ltr);
  Paint line(double width, [StrokeCap cap = StrokeCap.butt]) => filled()
    ..style = PaintingStyle.stroke
    ..strokeCap = cap
    ..strokeWidth = width;

  testWidgets('every shape poured is the shape asked for', (tester) async {
    final slim = Rect.fromLTWH(8, 6, 20, 60), uneven = _box.shift(const Offset(.3, .7));
    await _same(tester, 'a rectangle', (c) => c.drawRect(_box, filled()), (c) => c.pourRect(_box, filled()));
    await _same(tester, 'one between two pixels', (c) => c.drawRect(uneven, filled()), (c) => c.pourRect(uneven, filled()));
    await _same(tester, 'the outline of one', (c) => c.drawRect(_box, line(3)), (c) => c.pourRect(_box, line(3)));
    await _same(tester, 'a faint outline', (c) => c.drawRect(uneven, line(1.5)), (c) => c.pourRect(uneven, line(1.5)));
    for (final corner in [0.0, 1.0, 9.0, 30.0, 400.0]) {
      final shape = RRect.fromRectAndRadius(_box, Radius.circular(corner));
      await _same(tester, 'corners of $corner', (c) => c.drawRRect(shape, filled()), (c) => c.pourRRect(shape, filled()));
      await _same(tester, 'the outline of corners of $corner', (c) => c.drawRRect(shape, line(2)), (c) => c.pourRRect(shape, line(2)));
    }
    final odd = RRect.fromRectAndCorners(_box, topLeft: const Radius.circular(20), bottomRight: const Radius.elliptical(30, 12));
    await _same(tester, 'four different corners', (c) => c.drawRRect(odd, filled()), (c) => c.pourRRect(odd, filled()));
    for (final rect in [_box, slim, Rect.fromCenter(center: _box.center, width: 50, height: 50)]) {
      await _same(tester, 'an oval of ${rect.width} by ${rect.height}', (c) => c.drawOval(rect, filled(_glow)), (c) => c.pourOval(rect, filled(_glow)));
      await _same(tester, 'its outline', (c) => c.drawOval(rect, line(1)), (c) => c.pourOval(rect, line(1)));
    }
    await _same(tester, 'a circle', (c) => c.drawCircle(_box.center, 24, filled()), (c) => c.pourCircle(_box.center, 24, filled()));
    for (final (from, to) in [(_box.topLeft, _box.bottomRight), (_box.centerLeft, _box.centerRight), (_box.topCenter, _box.bottomCenter)]) {
      for (final cap in StrokeCap.values) {
        await _same(tester, 'a line from $from to $to, ${cap.name}', (c) => c.drawLine(from, to, line(3, cap)), (c) => c.pourLine(from, to, line(3, cap)));
      }
      // As drawLine has it, whatever the paint says.
      await _same(tester, 'one in a paint that fills', (c) => c.drawLine(from, to, filled()..strokeWidth = 3), (c) => c.pourLine(from, to, filled()..strokeWidth = 3));
    }
  });

  testWidgets('in a plain colour, and too small to see, a shape is drawn as it is asked for', (tester) async {
    const plain = Color(0xFF11CAAE);
    final paint = Paint()..color = plain;
    expect((Canvas c) => c.pourRect(_box, paint), paints..rect(rect: _box, color: plain));
    expect((Canvas c) => c.pourRRect(RRect.fromRectXY(_box, 4, 4), paint), paints..rrect(rrect: RRect.fromRectXY(_box, 4, 4), color: plain));
    expect((Canvas c) => c.pourLine(_box.topLeft, _box.bottomRight, paint), paints..line(p1: _box.topLeft, p2: _box.bottomRight, color: plain));
    expect((Canvas c) => c.pourOval(_box, paint), paintsExactlyCountTimes(#drawOval, 1));
    expect((Canvas c) => c.pourCircle(_box.center, .02, filled()), paintsExactlyCountTimes(#drawOval, 1));
  });

  for (final direction in TextDirection.values) {
    testWidgets('a box is what BoxDecoration draws, ${direction.name}', (tester) async {
      const hard = BorderSide(color: Color(0xFFE4EDFF), width: 5), faint = BorderSide(color: Color(0x66E4EDFF), width: 5);
      const shade = [BoxShadow(color: Color(0x99000000), blurRadius: 6, offset: Offset(0, 3))];
      const start = BorderRadiusDirectional.only(topStart: Radius.circular(18), bottomEnd: Radius.circular(9));
      final boxes = <String, (BoxDecoration, GradientBox)>{
        'plain': (const BoxDecoration(gradient: _across), const GradientBox(gradient: _across)),
        'round corners': (BoxDecoration(gradient: _across, borderRadius: BorderRadius.circular(14)), GradientBox(gradient: _across, borderRadius: BorderRadius.circular(14))),
        'corners by the reading direction': (const BoxDecoration(gradient: _across, borderRadius: start), const GradientBox(gradient: _across, borderRadius: start)),
        'a circle': (const BoxDecoration(gradient: _glow, shape: BoxShape.circle), const GradientBox(gradient: _glow, shape: BoxShape.circle)),
        'a circle in a line': (const BoxDecoration(gradient: _across, shape: BoxShape.circle, border: Border.fromBorderSide(hard)), const GradientBox(gradient: _across, shape: BoxShape.circle, border: Border.fromBorderSide(hard))),
        'a shadow': (BoxDecoration(gradient: _across, borderRadius: BorderRadius.circular(14), boxShadow: shade), GradientBox(gradient: _across, borderRadius: BorderRadius.circular(14), boxShadow: shade)),
        'a hard line': (BoxDecoration(gradient: _across, borderRadius: BorderRadius.circular(14), border: const Border.fromBorderSide(hard)), GradientBox(gradient: _across, borderRadius: BorderRadius.circular(14), border: const Border.fromBorderSide(hard))),
        'a faint line': (BoxDecoration(gradient: _across, borderRadius: BorderRadius.circular(14), border: const Border.fromBorderSide(faint)), GradientBox(gradient: _across, borderRadius: BorderRadius.circular(14), border: const Border.fromBorderSide(faint))),
        'a see-through colour under it': (BoxDecoration(color: const Color(0x80202830), gradient: _across, borderRadius: BorderRadius.circular(14)), GradientBox(color: const Color(0x80202830), gradient: _across, borderRadius: BorderRadius.circular(14))),
        'a line at one side': (const BoxDecoration(gradient: _across, border: Border(left: hard)), const GradientBox(gradient: _across, border: Border(left: hard))),
        'a line at the start': (const BoxDecoration(gradient: _across, border: BorderDirectional(start: hard, bottom: faint)), const GradientBox(gradient: _across, border: BorderDirectional(start: hard, bottom: faint))),
      };
      for (final MapEntry(key: name, value: (asked, poured)) in boxes.entries) {
        void draw(Canvas canvas, BoxDecoration box) {
          final painter = box.createBoxPainter(() {});
          painter.paint(canvas, _box.topLeft, ImageConfiguration(size: _box.size, textDirection: direction));
          painter.dispose();
        }

        await _same(tester, name, (c) => draw(c, asked), (c) => draw(c, poured),
            under: (c) => draw(c, BoxDecoration(boxShadow: asked.boxShadow, borderRadius: asked.borderRadius, shape: asked.shape)));
      }
    });
  }

  Widget all(BoxDecoration Function(BorderRadius? radius) box) => Directionality(
        textDirection: TextDirection.ltr,
        child: Column(children: [
          for (final radius in [null, BorderRadius.circular(8), BorderRadius.circular(40)]) SizedBox(width: 80, height: 60, child: DecoratedBox(decoration: box(radius))),
        ]),
      );

  testWidgets('none of them goes through textures of its own', (tester) async {
    await tester.pumpWidget(all((radius) => BoxDecoration(gradient: _across, borderRadius: radius)));
    expect(gradientShapes().map((s) => s.shape), ['rect', 'rrect', 'rrect']);
    await tester.pumpWidget(all((radius) => GradientBox(gradient: _across, borderRadius: radius)));
    expect(gradientShapes(), isEmpty);
    await tester.pumpWidget(const Directionality(textDirection: TextDirection.ltr, child: GradientFill(_across, child: SizedBox(width: 80, height: 60))));
    expect(gradientShapes(), isEmpty);
    await tester.pumpWidget(CustomPaint(painter: _Every(poured: false), size: _size));
    expect(gradientShapes().map((s) => s.shape), ['rect', 'rrect', 'oval', 'circle', 'line']);
    await tester.pumpWidget(CustomPaint(painter: _Every(poured: true), size: _size));
    expect(gradientShapes(), isEmpty);
  });

  // A phone and a browser draw none of them by its distance: a rectangle with a gradient straight down it is one drawing
  // there, and poured it was two, the whole of a chat's background or of the sky as the app opens. On Linux nothing but
  // the distance smooths an edge.
  testWidgets('anywhere but on a Mac and on Windows every shape is drawn as it is asked for', (tester) async {
    GradientShapes.hereForTest = false;
    await tester.pumpWidget(CustomPaint(painter: _Every(poured: true), size: _size));
    expect(gradientShapes().map((s) => s.shape), ['rect', 'rrect', 'oval', 'circle', 'line']);
    GradientShapes.hereForTest = null;
    expect(gradientShapes(), Platform.isMacOS || Platform.isWindows ? isEmpty : hasLength(5));
    GradientShapes.hereForTest = false;
    await tester.pumpWidget(all((radius) => GradientBox(gradient: _across, borderRadius: radius)));
    expect(gradientShapes().map((s) => s.shape), ['rect', 'rrect', 'rrect']);
  });

  testWidgets('a box that stays where it is keeps its gradient from one drawing to the next', (tester) async {
    for (final box in <BoxDecoration Function(Gradient)>[(g) => BoxDecoration(gradient: g), (g) => GradientBox(gradient: g)]) {
      final made = <Rect>[];
      final painter = box(_Counted(made)).createBoxPainter(() {});
      void draw(Offset at) => painter.paint(TestRecordingCanvas(), at, ImageConfiguration(size: _box.size, textDirection: TextDirection.ltr));
      draw(Offset.zero);
      draw(Offset.zero);
      expect(made, [Offset.zero & _box.size]);
      draw(const Offset(0, 4));
      expect(made, hasLength(2));
    }
  });
}

/// Says where it was made each time it is.
class _Counted extends LinearGradient {
  const _Counted(this.made) : super(colors: const [Color(0xFF0C2737), Color(0xFF11CAAE)]);
  final List<Rect> made;

  @override
  Shader createShader(Rect rect, {TextDirection? textDirection}) {
    made.add(rect);
    return super.createShader(rect, textDirection: textDirection);
  }
}

class _Every extends CustomPainter {
  _Every({required this.poured});
  final bool poured;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..shader = _across.createShader(_box, textDirection: TextDirection.ltr)
      ..strokeWidth = 2;
    final corners = RRect.fromRectXY(_box, 8, 8);
    if (poured) {
      canvas
        ..pourRect(_box, paint)
        ..pourRRect(corners, paint)
        ..pourOval(_box, paint)
        ..pourCircle(_box.center, 20, paint)
        ..pourLine(_box.topLeft, _box.bottomRight, paint);
    } else {
      canvas
        ..drawRect(_box, paint)
        ..drawRRect(corners, paint)
        ..drawOval(_box, paint)
        ..drawCircle(_box.center, 20, paint)
        ..drawLine(_box.topLeft, _box.bottomRight, paint);
    }
  }

  @override
  bool shouldRepaint(_Every old) => old.poured != poured;
}
