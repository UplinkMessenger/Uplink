import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ui/look/fx_cache.dart';
import 'package:ghost_messaging/ui/name_tags/name_tags.dart';

// Both layers are optional separately. Taken together, they have to draw
// something and leave room for the face or the contents of the card.
Future<void> _checkFrame(String id, Size size, CustomPainter Function(bool, double?) layer, {bool plate = false}) async {
  for (final time in <double?>[null, 2.75]) {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    for (final behind in [true, false]) {
      final painter = layer(behind, time);
      expect(painter.shouldRepaint(layer(behind, time)), isFalse, reason: id);
      expect(painter.shouldRepaint(layer(!behind, time)), isTrue, reason: id);
      final depth = canvas.getSaveCount();
      painter.paint(canvas, size);
      expect(canvas.getSaveCount(), depth, reason: id);
      // The face or card sits between the layers. Clear its centre to
      // check the foreground separately from halos drawn behind it.
      if (behind && !plate) {
        canvas.drawRect(
          Rect.fromCenter(center: size.center(Offset.zero), width: size.width / 3, height: size.height / 3),
          Paint()..blendMode = BlendMode.clear,
        );
      }
    }
    final picture = recorder.endRecording();
    final w = size.width.toInt(), h = size.height.toInt();
    final image = await picture.toImage(w, h);
    try {
      final pixels = (await image.toByteData())!.buffer.asUint8List();
      var visible = 0, clear = 0;
      for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
          final alpha = pixels[4 * (y * w + x) + 3];
          if (alpha > 32) visible++;
          if (alpha < 64 && (x - w / 2).abs() < w / 8 && (y - h / 2).abs() < h / 8) {
            clear++;
          }
        }
      }
      expect(visible, greaterThan(10), reason: '$id is blank at $time');
      if (plate) {
        // A name is drawn over a filled panel, unlike a profile frame.
        expect(clear, lessThan(w * h / 32), reason: '$id lacks a panel at $time');
      } else {
        expect(clear, greaterThan(w * h / 32), reason: '$id covers the middle at $time');
      }
    } finally {
      image.dispose();
      picture.dispose();
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('medallion glyphs fit the allotted square and preserve openings and pip counts', () {
    const center = Offset(38, 41);
    final box = Rect.fromCenter(center: center, width: 24, height: 24);
    for (final glyph in PlateGlyph.values) {
      final path = glyphPath(glyph, center, 24);
      if (glyph == PlateGlyph.emblem) {
        expect(path, isNull, reason: 'the emblem uses its own artwork');
        continue;
      }
      expect(path!.computeMetrics(), isNotEmpty, reason: glyph.name);
      // A Bézier control point may lie outside the square. Check the ink.
      final outside = Path.combine(PathOperation.difference, path, Path()..addRect(box));
      expect(outside.computeMetrics(), isEmpty, reason: glyph.name);
    }
    final ring = glyphPath(PlateGlyph.ring, center, 24)!;
    expect(ring.contains(center), isFalse);
    expect(ring.contains(center.translate(7, 0)), isTrue);
    for (final n in [0, 1, 2, 3, 4]) {
      final rank = glyphPath(PlateGlyph.pips, center, 24, pips: n, tall: 18)!;
      expect(rank.computeMetrics().length, n.clamp(1, 3));
      expect(rank.getBounds().height, closeTo(18, 0.01));
      expect(rank.getBounds().center.dx, closeTo(center.dx, 0.01));
    }
  });

  test('both Orbit designs render all shop levels and leave space for the core from level three', () async {
    final frames = orbitFrameLadder(), plates = orbitPlateLadder();
    expect(frames.map((f) => f.id).toSet(), hasLength(2 * orbitTop));
    expect(plates.map((f) => f.id).toSet(), hasLength(2 * orbitTop));
    for (final (index, frame) in frames.indexed) {
      final level = index % orbitTop + 1;
      final skin = index < orbitTop ? 'prismatic' : 'moonfae';
      final id = 'orbit-$level-$skin';
      final plate = plates[index];
      expect(frame.id, 'lv-orbit-frame-$skin-$level');
      expect(plate.id, 'lv-orbit-plate-$skin-$level');
      expect(orbitFrameOf(id).moonfae, frame.moonfae);
      expect(orbitPlateOf(id).moonfae, plate.moonfae);
      final geometry = orbitTagGeometry(id, 16);
      expect(geometry.end - geometry.start, closeTo(level >= 3 ? geometry.h * .2 : 0, .01));
      await _checkFrame(frame.id, const Size(96, 96), (behind, t) => AvatarFramePainter(frame, behind: behind, t: t));
      await _checkFrame(plate.id, const Size(250, 100), (behind, t) => ProfileFramePainter(plate, behind: behind, t: t), plate: true);
    }
  });

  test('avatar frames render and keep the face visible when still or moving', () async {
    expect(avatarFrames, isNotEmpty);
    expect(avatarFrames.map((f) => f.id).toSet(), hasLength(avatarFrames.length));
    for (final frame in avatarFrames) {
      await _checkFrame(frame.id, const Size(96, 96), (behind, t) => AvatarFramePainter(frame, behind: behind, t: t));
    }
  });

  test('profile and Orbit frames leave the card and name readable', () async {
    for (final frame in profileFrames) {
      await _checkFrame(frame.id, const Size(152, 204), (behind, t) => ProfileFramePainter(frame, behind: behind, t: t));
    }
    for (final (id, frame) in orbitPlates) {
      await _checkFrame(id, const Size(240, 120), (behind, t) => ProfileFramePainter(frame, behind: behind, t: t), plate: true);
    }
  });

  const panel = [Color(0xff134177), Color(0xff222231)];
  const accent = Color(0xff76ceff);
  const gold = Color(0xffffce73);
  final signatures = [
    for (final (i, sig) in PlateSig.values.indexed)
      NameplateStyle.inline(
        id: sig.name,
        sig: sig,
        look: PlateLook.metal,
        panel: panel,
        accent: accent,
        accent2: gold,
        body: PlateBody.values[i % PlateBody.values.length],
        trim: PlateTrim.values[i % PlateTrim.values.length],
        glyph: PlateGlyph.chevron,
        pips: 3,
      ),
  ];
  final treatments = [
    for (final look in PlateLook.values)
      NameplateStyle.inline(id: look.name, look: look, panel: panel, border: gold, border2: accent, pips: 2, dashed: true, gloss: true, lift: true, fillA: 0.4),
    for (final (i, fx) in PlateFx.values.indexed)
      NameplateStyle.inline(
        id: 'fx-${fx.name}',
        panel: panel,
        accent: accent,
        accent2: gold,
        fx: [fx],
        body: PlateBody.values[i % PlateBody.values.length],
        pattern: PanelPattern.values[i % PanelPattern.values.length],
        borderA: 0.8,
        lift: true,
      ),
    for (final (i, glyph) in PlateGlyph.values.indexed)
      NameplateStyle.inline(id: 'glyph-${glyph.name}', panel: panel, glyph: glyph, cap: i.isEven ? PlateCap.icon : PlateCap.disc, pips: 3, badgeArt: true),
  ];

  for (final (description, variants) in [('signature', signatures), ('inline', treatments)]) {
    testWidgets('$description styles reserve space around names in either direction', (tester) async {
      addTearDown(() {
        NameTag.debugTime = null;
        FxCache.clear();
      });
      for (final direction in TextDirection.values) {
        NameTag.debugTime = direction == TextDirection.ltr ? 0 : 2.75;
        final name = direction == TextDirection.ltr ? 'May' : 'ليلى';
        for (final s in variants) {
          final geometry = inlinePlateGeometry(s, 16);
          await tester.pumpWidget(
            Directionality(
              textDirection: direction,
              child: Center(
                child: NameTag(
                  name,
                  key: ValueKey(s.id),
                  plate: s,
                  style: const TextStyle(fontSize: 16, color: Color(0xffffffff)),
                ),
              ),
            ),
          );
          expect(tester.takeException(), isNull, reason: s.id);
          expect(find.bySemanticsLabel(name), findsOneWidget, reason: s.id);
          final box = tester.getRect(find.byType(NameTag));
          final text = tester.getRect(find.text(name));
          expect(text.left - box.left, closeTo(geometry.start, 0.01), reason: s.id);
          expect(box.right - text.right, closeTo(geometry.end, 0.01), reason: s.id);
          expect(text.width, greaterThan(0), reason: s.id);
          expect(box.contains(text.center), isTrue, reason: s.id);
        }
      }
    });
  }
}
