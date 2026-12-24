// Nameplates and what is worn with them (lib/ui/name_tags/name_tags.dart): moving and still plates, a role's colour
// over the name, and every moving part stopping together under reduced motion.
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/cosmetics.dart';
import 'package:ghost_messaging/ui/look/cosmetics_ui.dart';
import 'package:ghost_messaging/ui/look/ion_name.dart';
import 'package:ghost_messaging/ui/name_tags/name_tags.dart';
import 'package:ghost_messaging/ui/look/shader_name.dart';

import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';

const _text = TextStyle(fontSize: 18, color: Color(0xFF123456));
const _sunset = [Color(0xFFFF9900), Color(0xFFBB1188)];
const _plain = NameplateStyle.inline(id: 'plain', cap: PlateCap.fin, inkGradient: _sunset);
const _moving = NameplateStyle.inline(id: 'moving', cap: PlateCap.chip, shader: PlateShader.galaxy, panel: _sunset);

Future<void> _page(WidgetTester t, Widget body) async {
  final h = await SpaceHarness.load(t);
  await pumpScreen(t, h.sheet, Center(child: body), AppState());
  await t.pump();
}

Future<List<int>> _paint(CustomPainter painter, int width, int height) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  painter.paint(canvas, Size(width.toDouble(), height.toDouble()));
  expect(canvas.getSaveCount(), 1, reason: 'the next frame should start with an unchanged transform');
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final rgba = (await image.toByteData())!;
  final opaque = List<int>.generate(width * height, (i) => rgba.getUint8(4 * i + 3));
  image.dispose();
  picture.dispose();
  return opaque;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('replacing a static plate with a moving one starts playback and switching back releases it', (t) async {
    final plate = ValueNotifier(_plain);
    addTearDown(plate.dispose);
    final clock = IonClock.instance, prior = clock.users;
    await _page(
      t,
      ValueListenableBuilder(
        valueListenable: plate,
        builder: (context, value, _) => NameTag('Kai', plate: value, style: _text),
      ),
    );
    expect(clock.users, prior);
    expect(find.descendant(of: find.byType(NameTag), matching: find.byType(ShaderMask)), findsOneWidget);
    plate.value = _moving;
    await t.pump();
    expect(clock.users, prior + 1);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('Kai'), findsOneWidget);
    plate.value = _plain;
    await t.pump();
    expect(clock.users, prior);
    await t.pumpWidget(const SizedBox());
    expect(clock.users, prior);
  });

  testWidgets('a role color overrides the name gradient but keeps the same plate dimensions', (t) async {
    final role = ValueNotifier<Color?>(null);
    addTearDown(role.dispose);
    await _page(
      t,
      ValueListenableBuilder(
        valueListenable: role,
        builder: (context, value, _) => NameTag('Kai', plate: _plain, style: _text, textColor: value),
      ),
    );
    final size = t.getSize(find.byType(NameTag));
    final mask = find.descendant(of: find.byType(NameTag), matching: find.byType(ShaderMask));
    expect(mask, findsOneWidget);
    role.value = const Color(0xFF9944AA);
    await t.pump();
    expect(mask, findsNothing);
    expect(t.widget<Text>(find.text('Kai')).style?.color, role.value);
    expect(t.getSize(find.byType(NameTag)), size);
  });

  testWidgets('switching to reduced motion detaches the avatar, card, name and plate together', (t) async {
    final still = ValueNotifier(false);
    addTearDown(still.dispose);
    final clock = IonClock.instance, prior = clock.users;
    await _page(
      t,
      ValueListenableBuilder(
        valueListenable: still,
        builder: (context, value, _) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: value),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CardFrame(id: 'star-spine', child: SizedBox(width: 130, height: 190)),
              const DressedFace(
                face: SizedBox.square(dimension: 84),
                size: 84,
                cosmetics: Cosmetics(decoration: 'lotus'),
              ),
              const OrbitTag('Kai', 'orbit', _text),
              ShaderNameText('Ash', effect: value ? 'unknown-effect' : 'prism', style: _text),
              const NameTag('Nova', plate: _moving, style: _text),
            ],
          ),
        ),
      ),
    );
    final active = clock.users - prior;
    expect(active, 7, reason: 'front and back of the card and face, both tags, and the name');
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump(const Duration(milliseconds: 230));
    still.value = true;
    await t.pump();
    expect(clock.users, prior);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pump();
    expect(find.text('Ash'), findsOneWidget);
    expect(find.byKey(const ValueKey('shader-name-unknown-effect')), findsOneWidget);
    still.value = false;
    await t.pump();
    expect(clock.users, prior + active);
    await t.pumpWidget(const SizedBox());
    expect(clock.users, prior);
  });

  testWidgets('a plate with a swept edge repaints when its colors change without shifting the name', (t) async {
    final color = ValueNotifier(_sunset.first);
    addTearDown(color.dispose);
    await _page(
      t,
      ValueListenableBuilder(
        valueListenable: color,
        builder: (context, tone, _) => NameTag(
          'Rhea',
          style: _text,
          plate: NameplateStyle(id: 'edge', body: PlateBody.sweep, cap: PlateCap.none, panel: _sunset, accent: tone),
        ),
      ),
    );
    final paint = find.byWidgetPredicate((w) => w is CustomPaint && w.painter is NameplatePainter);
    NameplatePainter painter() => t.widget<CustomPaint>(paint).painter! as NameplatePainter;
    final first = painter();
    final before = t.getRect(find.text('RHEA').last);
    color.value = _sunset.last;
    await t.pump();
    expect(painter().shouldRepaint(first), isTrue);
    expect(t.getRect(find.text('RHEA').last), before);
    expect(painter().s.accent, color.value);
  });

  test('an inset icon or bare plate reserves no separate medallion', () {
    const rect = Rect.fromLTWH(10, 10, 80, 65);
    for (final cap in PlateCap.values) {
      expect(capOutline(cap, rect).computeMetrics().isNotEmpty, cap.fused, reason: cap.name);
    }
  });

  test('a directional avatar trail has finite opacity and fades within the selected arc', () {
    for (final rising in [false, true]) {
      final stops = AvatarFrameKit.trail(90, rising: rising);
      expect(stops, hasLength(25));
      expect(stops[0], rising ? 0 : 1);
      expect(stops[3], 0.5);
      expect(stops[6], rising ? 1 : 0);
      expect(stops.skip(7), everyElement(0));
      expect(AvatarFrameKit.trail(0, rising: rising), everyElement(0));
    }
  });

  test('mirrored wings are drawn on both sides and leave the center of the portrait clear', () async {
    for (final moon in [false, true]) {
      final frame = AvatarFrame('test-wings', 'Wings', 'Side pair', (k) {
        expect(k.wingKind, moon ? PlateSig.fairy : PlateSig.holo);
        final tri = k.shape(AvShape.tri, 1);
        expect(tri.contains(k.o), isTrue);
        expect(tri.getBounds().top, closeTo(k.o.dy - k.r, 0.01));
        k.wing(k.wingKind, mirror: true);
      }, moonfae: moon);
      final alpha = await _paint(AvatarFramePainter(frame, behind: true), 160, 160);
      expect(alpha[80 * 160 + 80], 0);
      for (final right in [true, false]) {
        final dots = [
          for (var i = 0; i < alpha.length; i++)
            if ((i % 160 >= 80) == right && alpha[i] > 30) i,
        ];
        expect(dots, isNotEmpty);
      }
    }
  });

  test('a reverse light wraps across the end of a profile frame and leaves the inside clear', () async {
    final frame = ProfileFrame('lit', 'Edge', 'reverse', (k) {
      final edge = k.rr();
      k.glowLine(edge, 0.08);
      k.runner(edge, reverse: true, phase: 0.04);
    });
    final front = await _paint(ProfileFramePainter(frame, behind: false, t: 0), 160, 220);
    final back = await _paint(ProfileFramePainter(frame, behind: true, t: 0), 160, 220);
    expect(back, everyElement(0));
    expect(front[160 * 110 + 80], 0);
    expect(front.where((a) => a > 10).length, greaterThan(100));
  });
}
