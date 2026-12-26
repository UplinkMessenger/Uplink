import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/accent.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/art/stardust_icon.dart';
import 'package:ghost_messaging/chat/typing.dart';
import 'package:ghost_messaging/main.dart' show InkOverrides, ghostTypography;
import 'package:ghost_messaging/me/cosmetics.dart';
import 'package:ghost_messaging/perf/pictures_away.dart';
import 'package:ghost_messaging/ui/common/common.dart' show GhostPage;
import 'package:ghost_messaging/ui/look/cosmetics_ui.dart';
import 'package:ghost_messaging/ui/look/fx_cache.dart';
import 'package:ghost_messaging/ui/calls/hangout_screen.dart' show HangoutChat;
import 'package:ghost_messaging/ui/look/ion_name.dart';
import 'package:ghost_messaging/ui/name_tags/name_tags.dart';
import 'package:ghost_messaging/ui/wallet/stardust_pass.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:glacier/glacier.dart';

import '../../support/space_call_harness.dart';
import '../../support/space_store.dart';

// The front-end performance audit of 2026-12-21, second pass, batch "plates": what the names, plates and frames that move
// still cost. Counted (frames drawn, widgets built, lists laid out, paths drawn, bytes of picture held), never timed. Each
// measurement prints `PERF|<finding>|<what>|<number>|<unit>`. A megabyte is 1,048,576 bytes.

void _perf(String id, String what, num n, String unit) => debugPrint('PERF|$id|$what|$n|$unit');

/// Frames really drawn: a pump draws one only where something asked for it.
int _frames = 0;
bool _countingFrames = false;
void _countFrames(WidgetTester t) {
  if (_countingFrames) return;
  _countingFrames = true;
  t.binding.addPersistentFrameCallback((_) => _frames++);
}

/// The cosmetics' art as [load] answers it (null: not in the build), as test/ui/look/cosmetic_rendering_actions_test.dart.
void _assets(WidgetTester t, Future<ByteData?> Function(String key) load) {
  final messenger = t.binding.defaultBinaryMessenger;
  final previous = messenger.allMessagesHandler;
  addTearDown(() => messenger.allMessagesHandler = previous);
  messenger.allMessagesHandler = (channel, handler, msg) {
    if (channel == 'flutter/assets' && msg != null) {
      final key = utf8.decode(msg.buffer.asUint8List(msg.offsetInBytes, msg.lengthInBytes));
      if (key.startsWith('assets/cosmetics/')) return load(key);
    }
    return previous == null ? handler?.call(msg) : previous(channel, handler, msg);
  };
}

/// Lets files be read and pictures decode, which they do off the test's own clock. By whole refreshes of a screen, three
/// at a time: between two of them the names' clock can't always rest.
Future<void> _real(WidgetTester t, {int turns = 8}) async {
  for (var i = 0; i < turns; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pump(const Duration(milliseconds: 50));
  }
}

/// A piece on the clock that notes the time each of its pictures is drawn at.
class _Reader extends CustomPainter {
  _Reader(this.at) : super(repaint: IonClock.instance);
  final List<double> at;
  @override
  void paint(Canvas canvas, Size size) => at.add(IonClock.instance.seconds);
  @override
  bool shouldRepaint(_Reader old) => false;
}

/// A wing of light as it was drawn: its shape, the paths of the hexagon net in it, and the net's paint.
typedef _Wing = ({Path shape, List<Path> net, Paint paint});

/// The paths [draw] draws, and the wings of light among them.
({int paths, List<_Wing> wings}) _drawnBy(void Function(Canvas canvas) draw) {
  final canvas = TestRecordingCanvas();
  draw(canvas);
  var paths = 0;
  Path? clip;
  final wings = <_Wing>[];
  for (final RecordedInvocation(:invocation) in canvas.invocations) {
    if (invocation.memberName == #clipPath) clip = invocation.positionalArguments.first as Path;
    if (invocation.memberName != #drawPath) continue;
    paths++;
    final path = invocation.positionalArguments[0] as Path, paint = invocation.positionalArguments[1] as Paint;
    // The net's own light: white at thirty-five hundredths, in a line.
    if (paint.style != PaintingStyle.stroke || paint.shader != null || (paint.color.a - 0.35).abs() > 0.001 || paint.color.r < 1) continue;
    if (wings.isEmpty || !identical(wings.last.shape, clip)) wings.add((shape: clip!, net: [], paint: paint));
    wings.last.net.add(path);
  }
  return (paths: paths, wings: wings);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final art = CosmeticArt.instance;
  final clock = IonClock.instance;

  AccentSheets? sheets;
  Future<Widget> host(WidgetTester tester, Widget child, {bool still = false}) async {
    final accents = sheets ??= (await tester.runAsync(AccentSheets.load))!;
    final app = AppState()..setLook(Look.values.first);
    return Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: MediaQueryData(devicePixelRatio: 2, disableAnimations: still),
        child: GlacierTheme(sheet: accents.of(app), attrs: ghostAttrs(app, 'desktop'), child: Center(child: child)),
      ),
    );
  }

  Future<Uint8List> shot(WidgetTester tester, GlobalKey key) async {
    final box = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    return (await tester.runAsync(() async {
      final image = await box.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      return bytes!.buffer.asUint8List();
    }))!;
  }

  /// The screen says it refreshes [hz] times a second, as a real one does (the test's own always says 60).
  void screenSays(WidgetTester tester, double hz) {
    tester.view.display.refreshRate = hz;
    addTearDown(tester.view.display.resetRefreshRate);
  }

  /// A second of the screen at [hz]: the frames drawn and the pictures FxCache made in it.
  Future<({int frames, int drawn})> aSecond(WidgetTester tester, [int hz = 60]) async {
    final f = _frames, d = FxCache.drawn;
    for (var i = 0; i < hz; i++) {
      await tester.pump(Duration(microseconds: (1e6 / hz).ceil()));
    }
    return (frames: _frames - f, drawn: FxCache.drawn - d);
  }

  setUp(() {
    FxCache.clear();
    art.reset({});
  });
  tearDown(() {
    NameTag.debugTime = null;
    FxCache.enabled = true;
    FxCache.clear();
    art.reset();
  });

  const plate = NameTag('Matt Wisniewski', id: 'galaxy-5-prismatic-uplink', style: TextStyle(fontSize: 15));
  const pass = SizedBox(width: 360, child: StardustPass(headline: 'Earn up to', reward: '100 Stardust', detail: 'For each friend'));
  Widget name(String id) => NameEffectText('Finch', id: id, style: const TextStyle(fontSize: 24));

  /// How far the jewel on the Stardust pass has gone round, and a name's effect, in sight or not.
  double drift(WidgetTester t) => t.widgetList<StardustIcon>(find.byType(StardustIcon, skipOffstage: false)).map((i) => i.drift).whereType<Animation<double>>().single.value;
  double light(WidgetTester t) {
    final painted = find.descendant(
      of: find.byType(NameEffectText, skipOffstage: false),
      matching: find.byWidgetPredicate((w) => w is CustomPaint && w.painter != null, skipOffstage: false),
      skipOffstage: false,
    );
    return ((t.widget<CustomPaint>(painted).painter as dynamic).move as Animation<double>).value;
  }

  // plates1: every moving name, plate and frame was brought to thirty pictures a second but the free Shimmer and Rainbow,
  // a texture that slides and the Stardust pass, each of which had a ticker of its own and drew the whole window at every
  // refresh of the screen.
  group('plates1: the names and the pass with tickers of their own', () {
    for (final (says, piece) in [
      ('one Shimmer name', name('shimmer')),
      ('one Rainbow name', name('rainbow')),
      ('one name whose texture slides', name('flame')),
      ('the Stardust pass', pass),
    ]) {
      testWidgets('$says: the frames it asks for', (tester) async {
        _countFrames(tester);
        final flame = CosmeticCatalog.find(CosmeticKind.name, 'flame')!;
        _assets(tester, (key) async => key == flame.asset ? ByteData.sublistView(File('test/fixtures/circle-face.png').readAsBytesSync()) : null);
        await tester.pumpWidget(await host(tester, piece));
        await _real(tester);
        // The texture's picture read: it slides once it is here, on a layer of its own.
        final layer = find.descendant(of: find.byType(NameEffectText), matching: find.byType(RepaintBoundary));
        for (var i = 0; i < 300 && piece != pass && layer.evaluate().isEmpty; i++) {
          await _real(tester, turns: 1);
        }
        for (final hz in [60, 120]) {
          screenSays(tester, hz.toDouble());
          await aSecond(tester, hz);
          final s = await aSecond(tester, hz);
          _perf('plates1', 'frames in one second on a $hz Hz screen, $says in front and nothing else moving', s.frames, 'frames');
          expect(s.frames, inInclusiveRange(28, 32), reason: 'was $hz: it takes thirty steps a second');
        }
        await tester.pumpWidget(const SizedBox());
        expect(clock.users, 0);
        expect(clock.running, isFalse);
        // The frame it had asked for already, and then none.
        await tester.pump(const Duration(milliseconds: 5));
        expect((await aSecond(tester)).frames, 0);
      });
    }

    testWidgets('a Shimmer name, a Rainbow name and a nameplate at once', (tester) async {
      _countFrames(tester);
      await tester.pumpWidget(await host(tester, Column(mainAxisSize: MainAxisSize.min, children: [name('shimmer'), name('rainbow'), plate])));
      await tester.pump();
      final s = await aSecond(tester);
      _perf('plates1', 'frames in one second on a 60 Hz screen, a Shimmer name, a Rainbow name and a moving nameplate in front', s.frames, 'frames');
      expect(s.frames, inInclusiveRange(25, 32), reason: 'was 60: the three move in the same frames');
      expect(s.drawn, inInclusiveRange(25, 31), reason: 'the plate goes on as it did');
      await tester.pumpWidget(const SizedBox());
      expect(clock.users, 0);
    });

    testWidgets('a nameplate that comes a refresh after a Rainbow name', (tester) async {
      _countFrames(tester);
      Widget both(bool second) => Column(mainAxisSize: MainAxisSize.min, children: [name('rainbow'), if (second) plate]);
      await tester.pumpWidget(await host(tester, both(false)));
      await tester.pump(const Duration(microseconds: 16667));
      await tester.pumpWidget(await host(tester, both(true)), duration: const Duration(microseconds: 16667));
      await aSecond(tester);
      expect((await aSecond(tester)).frames, inInclusiveRange(28, 32), reason: 'the name falls in with the clock the plate goes by');
      await tester.pumpWidget(const SizedBox());
    });

    // Where such names are met: at the head of each message in a space's chat.
    testWidgets('a space\'s chat whose people wear them', (tester) async {
      _countFrames(tester);
      final h = await SpaceHarness.load(tester);
      final room = h.room();
      await room.open();
      await room.greets(const HangoutPerson('a', name: 'Maya Chen', cosmetics: Cosmetics(name: 'shimmer')));
      await room.greets(const HangoutPerson('c', name: 'Riley', cosmetics: Cosmetics(name: 'rainbow')));
      final now = DateTime.now();
      for (var i = 0; i < 20; i++) {
        await room.says(HangoutMessage(id: 'm$i', from: i.isEven ? 'a' : 'c', name: i.isEven ? 'Maya Chen' : 'Riley', text: 'Line $i, said a while ago', at: now.subtract(Duration(minutes: 60 - i)).millisecondsSinceEpoch));
      }
      tester.view.physicalSize = const Size(1000, 800) * 2;
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final state = AppState()..setTheme('dark');
      await tester.pumpWidget(AppScope(
        state: state,
        child: WidgetsApp(
          color: const Color(0xFF4F5BD5),
          debugShowCheckedModeBanner: false,
          pageRouteBuilder: <T>(RouteSettings s, WidgetBuilder b) => PageRouteBuilder<T>(settings: s, pageBuilder: (c, _, _) => b(c)),
          builder: (context, child) => GlacierTheme(
            sheet: h.sheet,
            attrs: ghostAttrs(state, 'desktop'),
            typography: ghostTypography('noto'),
            child: InkOverrides(child: GlacierToastProvider(child: child!)),
          ),
          home: GhostPage(title: '# Friday hang', body: HangoutChat(room: room)),
        ),
      ));
      await _real(tester);
      final names = find.byWidgetPredicate((w) => w is NameEffectText && w.id.isNotEmpty).evaluate().length;
      expect(names, greaterThan(5), reason: 'a name at the head of each message in view');
      expect(find.byKey(const ValueKey('name-shimmer')), findsWidgets);
      expect(find.byKey(const ValueKey('name-rainbow')), findsWidgets);
      await aSecond(tester);

      var built = 0, painted = 0;
      debugOnRebuildDirtyWidget = (_, _) => built++;
      debugOnProfilePaint = (_) => painted++;
      final ({int drawn, int frames}) s;
      try {
        s = await aSecond(tester);
      } finally {
        debugOnRebuildDirtyWidget = null;
        debugOnProfilePaint = null;
      }
      // What a second lays out: the framework says each by name.
      final laid = <String>[];
      final print = debugPrint;
      debugPrint = (line, {wrapWidth}) => laid.add('$line');
      debugPrintLayouts = true;
      try {
        await aSecond(tester);
      } finally {
        debugPrintLayouts = false;
        debugPrint = print;
      }
      final lists = laid.where((l) => RegExp(r'^Laying out .*Render\w*Viewport').hasMatch(l)).length;
      const says = 'in one second on a 60 Hz screen, a space\'s chat at rest with a Shimmer or Rainbow name at the head of its messages';
      _perf('plates1', 'frames $says', s.frames, 'frames');
      _perf('plates1', 'widgets built $says ($names names)', built, 'widgets');
      _perf('plates1', 'times the list of messages was laid out $says', lists, 'times');
      _perf('plates1', 'objects painted $says', painted, 'objects');
      expect(s.frames, inInclusiveRange(25, 32), reason: 'was 60');
      expect((built, lists), (0, 0), reason: 'a name moves by being painted again: nothing is built or laid out for it');
      expect(painted, lessThanOrEqualTo(32 * names * 5), reason: 'the names alone, each with its few objects');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
    });

    // Drawn at thirty moments a second, each is drawn at its moment as it was: the same light at the same share of its
    // four seconds.
    for (final id in ['shimmer', 'rainbow']) {
      testWidgets('$id at seven moments, pixel for pixel', (tester) async {
        final key = GlobalKey(), wanted = GlobalKey();
        final share = ValueNotifier<double>(0);
        addTearDown(share.dispose);
        final p = CosmeticCatalog.find(CosmeticKind.name, id)!;
        final a = p.accent, b = p.second ?? p.accent;
        Gradient light(double v) => id == 'shimmer'
            ? LinearGradient(colors: [a, b, a], stops: const [0.35, 0.5, 0.65], begin: Alignment(-1 - 2 + 4 * v, 0), end: Alignment(1 - 2 + 4 * v, 0))
            : LinearGradient(colors: [for (var i = 0; i <= 6; i++) HSVColor.fromAHSV(1, ((i / 6) * 360 + v * 360) % 360, 0.65, 1).toColor()]);
        await tester.pumpWidget(await host(
          tester,
          Row(mainAxisSize: MainAxisSize.min, children: [
            RepaintBoundary(key: key, child: name(id)),
            RepaintBoundary(
              key: wanted,
              child: ValueListenableBuilder(
                valueListenable: share,
                builder: (_, v, child) => ShaderMask(blendMode: BlendMode.srcIn, shaderCallback: (rect) => light(v).createShader(rect), child: child),
                child: const Text('Finch', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 24, color: Color(0xFFFFFFFF))),
              ),
            ),
          ]),
        ));
        var at = 0.0;
        for (final step in [0.0, 0.5, 0.5, 0.7, 1.3, 1.0, 0.9]) {
          at += step;
          share.value = at / 4 % 1;
          await tester.pump(Duration(microseconds: (step * 1e6).round()));
          final drawn = await shot(tester, key);
          expect(drawn.any((b) => b != 0), isTrue);
          expect(listEquals(drawn, await shot(tester, wanted)), isTrue, reason: '$id after $at seconds');
        }
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('the jewel on the pass is where it was at each moment', (tester) async {
      await tester.pumpWidget(await host(tester, pass));
      expect(drift(tester), 0);
      var at = 0.0;
      for (final step in [0.5, 0.5, 1.7, 10.0, 25.0]) {
        at += step;
        await tester.pump(Duration(microseconds: (step * 1e6).round()));
        expect(drift(tester), closeTo(at / 36 % 1, 1e-6), reason: 'after $at seconds');
      }
      await tester.pumpWidget(const SizedBox());
    });
  });

  // plates2: the light in Prismatic's wings is a net of hexagons, each of which was a path of its own, made and drawn anew
  // at every tick though only the canvas turns under it.
  group('plates2: the hexagon net in Prismatic\'s wings', () {
    // Impeller draws the app, but Skia in a browser and, unless they are run with --enable-impeller, the tests: what is
    // counted here says by which.
    final impeller = ui.ImageFilter.isShaderFilterSupported, by = impeller ? 'Impeller' : 'Skia';

    /// [says] drawn at a moment and at the next: what it takes.
    void count(String says, void Function(Canvas canvas, double t) draw) {
      final one = _drawnBy((c) => draw(c, 1)), next = _drawnBy((c) => draw(c, 1.5));
      final net = [for (final w in one.wings) ...w.net], then = [for (final w in next.wings) ...w.net];
      final made = then.where((p) => !net.any((q) => identical(p, q))).length;
      _perf('plates2', 'paths drawn with $by for one moment of $says', one.paths, 'paths');
      _perf('plates2', 'of those, paths drawn with $by for the hexagon nets of its ${one.wings.length} wings', net.length, 'paths');
      _perf('plates2', 'paths made with $by for those nets at the next moment', made, 'paths');
      expect(net, isNotEmpty);
      expect(then.length, net.length);
      expect(made, 0, reason: 'the net a wing had is the net it has');
      if (impeller) {
        expect(net.length, lessThanOrEqualTo(9 * one.wings.length), reason: 'was a path for every hexagon, some 170 a wing');
        expect(one.paths, lessThanOrEqualTo(110));
      }
    }

    test('a face in the Lotus frame, its wings behind it', () {
      count('a face in a level 5 Lotus frame with Prismatic wings (the pass behind the face)', (c, t) => AvatarFramePainter(lotusFrame(5, moonfae: false), behind: true, t: t).paint(c, const Size(57, 57)));
    });

    test('a profile card in the Star Spine', () {
      count('a 320 by 480 profile card in a level 5 Star Spine with Prismatic wings', (c, t) => ProfileFramePainter(starSpineOf('star-spine-5-prismatic'), behind: false, t: t).paint(c, const Size(320, 480)));
    });

    testWidgets('a Galaxy nameplate', (tester) async {
      FxCache.enabled = false;
      NameTag.debugTime = 1;
      await tester.pumpWidget(await host(tester, plate));
      final of = find.descendant(of: find.byType(NameTag), matching: find.byWidgetPredicate((w) => w is CustomPaint && w.painter != null));
      final painter = tester.widget<CustomPaint>(of).painter!, size = tester.getSize(of);
      count('a level 5 Galaxy nameplate with Prismatic wings, its name in 15 point letters', (c, t) {
        NameTag.debugTime = t;
        painter.paint(c, size);
      });
    });

    /// The first two wings of light, the upper and the lower, at each size they are worn at ([h]: the wing's plate height),
    /// with the box their net was laid out in: a Lotus's, whose larger wings come first, at the size those are that high.
    Iterable<({String says, double h, Rect box, _Wing wing})> worn() sync* {
      for (final (says, h) in [('a 32 point face in a Lotus, the smaller wings', 3.52), ('a 40 point face in a Lotus, the larger', 6.8), ('a face of 80', 13.6), ('a nameplate', 22.5), ('a profile card', 51.2)]) {
        final size = h / 0.34 * 2 * AvatarFramePainter.box;
        final wings = _drawnBy((c) => AvatarFramePainter(lotusFrame(5, moonfae: false), behind: true, t: 1).paint(c, Size.square(size))).wings;
        expect(wings, hasLength(8));
        for (final up in [true, false]) {
          final k = up ? 1.0 : 0.82, x0 = -h * 0.1;
          final box = Rect.fromPoints(Offset(x0 - 1.42 * h * k * 1.36, 0), Offset(x0, (up ? -1 : 1) * h * 0.9 * k)).inflate(h * 0.1);
          yield (says: '$says, the ${up ? 'upper' : 'lower'} wing', h: h, box: box, wing: wings[up ? 0 : 1]);
        }
      }
    }

    /// The hexagons of a net as it was laid out in [r]: their middles, row by row.
    Iterable<Offset> middles(Rect r, double k) sync* {
      final w = k * math.sqrt(3);
      var row = 0;
      for (var y = r.top - k; y < r.bottom + k; y += k * 1.5, row++) {
        for (var x = r.left - w + (row.isOdd ? w / 2 : 0); x < r.right + w; x += w) {
          yield Offset(x, y);
        }
      }
    }

    // Whatever draws them: every hexagon that reaches into its wing is drawn, once, where it was; and no two of one path
    // come near each other, so an edge that two of them share is still drawn twice, and as bright.
    test('each hexagon of the net is drawn once, where it was', () {
      for (final (:says, :h, :box, :wing) in worn()) {
        final k = h * 0.08, reach = wing.shape.getBounds().inflate(wing.paint.strokeWidth / 2);
        final left = <Offset>[];
        for (final path in wing.net) {
          // The middle of each, from its six corners.
          final own = [for (final line in path.computeMetrics()) [for (var i = 0; i < 6; i++) line.getTangentForOffset(line.length * i / 6)!.position].reduce((a, b) => a + b) / 6];
          for (var i = 1; i < own.length; i++) {
            expect([for (final other in own.take(i)) (own[i] - other).distance].reduce(math.min), greaterThan(5 * k), reason: '$says: two of one path');
          }
          left.addAll(own);
        }
        for (final at in middles(box, k)) {
          final before = left.length;
          left.removeWhere((m) => (m - at).distance < k * 0.01);
          final seen = Rect.fromCenter(center: at, width: k * math.sqrt(3), height: 2 * k).overlaps(reach);
          expect(before - left.length, seen ? 1 : lessThanOrEqualTo(1), reason: '$says: the hexagon at $at, ${seen ? 'in the wing' : 'out of it'}');
        }
        expect(left, isEmpty, reason: '$says: none where there was none');
      }
    });

    // The net as it was drawn, a path for every hexagon, against the net as it is, turned as the wings are and as they
    // beat, at one, two and three pixels a point.
    testWidgets('the net looks as it did when every hexagon was a path of its own', (tester) async {
      final unlike = <String>[];
      for (final (:says, :h, :box, :wing) in worn()) {
        final was = [
          for (final at in middles(box, h * 0.08))
            Path()..addPolygon([for (var i = 0; i < 6; i++) at + Offset(h * 0.08 * math.cos(math.pi / 6 + i * math.pi / 3), h * 0.08 * math.sin(math.pi / 6 + i * math.pi / 3))], true),
        ];
        for (final dpr in [1.0, 2.0, 3.0]) {
          for (final turn in [0.0, 0.03, -0.055, 0.32, -0.59]) {
            Future<Uint8List> picture(List<Path> net) async => (await tester.runAsync(() async {
                  final side = (h * 5 * dpr).ceil() + 8;
                  final recorder = ui.PictureRecorder();
                  final c = Canvas(recorder)
                    ..drawColor(const Color(0xFF3A4A80), BlendMode.src)
                    ..translate(side * 0.75 + 0.3, side / 2 + 0.7)
                    ..scale(dpr)
                    ..rotate(turn)
                    ..clipPath(wing.shape);
                  for (final path in net) {
                    c.drawPath(path, wing.paint);
                  }
                  final picture = recorder.endRecording();
                  final image = await picture.toImage(side, side);
                  final bytes = await image.toByteData();
                  image.dispose();
                  picture.dispose();
                  return bytes!.buffer.asUint8List();
                }))!;
            final a = await picture(was), b = await picture(wing.net);
            var most = 0, off = 0, lit = 0;
            for (var i = 0; i < a.length; i += 4) {
              var by = 0;
              for (var j = 0; j < 4; j++) {
                by = math.max(by, (a[i + j] - b[i + j]).abs());
              }
              most = math.max(most, by);
              if (by > 2) off++;
              if (a[i] != 0x3A) lit++;
            }
            final where = '$says at $dpr pixels a point turned $turn';
            expect(lit, isPositive, reason: where);
            // Impeller looks at four points of each pixel. One that lies on an edge of two hexagons may be taken for the one
            // or the other, as it is where the wing stands a hair's breadth elsewhere: that far, a pixel here and there.
            if (impeller ? most > 12 || off > 6 : most > 0) unlike.add('$where: by $most levels of 255 at most, $off of $lit pixels by more than 2');
          }
        }
      }
      expect(unlike, isEmpty);
    });
  });

  // plates3: a list builds the rows up to 250 points past its window and draws none of them, and a moving piece in one of
  // them kept the clock going: the whole window sent to be drawn thirty times a second with nothing in it changed.
  group('plates3: a moving piece built but out of sight', () {
    /// A list in a window 300 points high, [piece] the only thing in it that moves, a hundred points below its foot.
    Widget list(ScrollController scroll, Widget piece) => SizedBox(
          width: 420,
          height: 300,
          child: ListView(controller: scroll, children: [const SizedBox(height: 400), Align(alignment: Alignment.centerLeft, child: piece), const SizedBox(height: 900)]),
        );

    for (final (says, piece) in [('a Galaxy nameplate', plate), ('a Shimmer name', name('shimmer')), ('the Stardust pass', pass)]) {
      testWidgets('$says just below the window\'s foot, brought in and taken out again', (tester) async {
        _countFrames(tester);
        final scroll = ScrollController();
        addTearDown(scroll.dispose);
        await tester.pumpWidget(await host(tester, list(scroll, piece)));
        final first = await aSecond(tester);
        await _real(tester);
        await aSecond(tester);
        final rest = await aSecond(tester);
        _perf('plates3', 'frames in a second on a 60 Hz screen, $says built a hundred points below the window\'s foot and nothing else moving', rest.frames, 'frames');
        if (piece == plate) {
          expect(first.drawn, 0, reason: 'none of it is drawn');
          expect(rest.drawn, 0);
        }
        expect(rest.frames, 0, reason: 'was 60: nobody sees it move');
        // Brought into sight it moves, taken out of it it does not hold the window up.
        scroll.jumpTo(300);
        await tester.pump();
        final seen = await aSecond(tester);
        expect(seen.frames, greaterThanOrEqualTo(25), reason: 'moving again at once');
        if (piece == plate) expect(seen.drawn, inInclusiveRange(25, 31));
        scroll.jumpTo(0);
        await aSecond(tester);
        final gone = await aSecond(tester);
        _perf('plates3', 'frames in a second, $says scrolled out of the window again', gone.frames, 'frames');
        expect(gone.frames, 0, reason: 'was 60');
        await tester.pumpWidget(const SizedBox());
        expect(clock.users, 0);
        expect(clock.running, isFalse);
      });
    }

    testWidgets('it goes on from the moment it was last drawn at, with no jump', (tester) async {
      _countFrames(tester);
      final scroll = ScrollController(), at = <double>[];
      addTearDown(scroll.dispose);
      clock.attach();
      await tester.pumpWidget(await host(tester, list(scroll, CustomPaint(size: const Size(40, 20), painter: _Reader(at)))));
      scroll.jumpTo(300);
      await aSecond(tester);
      scroll.jumpTo(0);
      await aSecond(tester);
      await aSecond(tester);
      final left = at.last, n = at.length;
      scroll.jumpTo(300);
      await aSecond(tester);
      final back = at.sublist(n);
      expect(back.length, inInclusiveRange(25, 32));
      debugPrint('PLATES3|last drawn at $left, then at ${back.take(4).toList()}');
      expect(back.first - left, inInclusiveRange(0, 0.11), reason: 'was two seconds on: the clock stood while it was out of sight');
      expect([for (var i = 1; i < back.length; i++) back[i] - back[i - 1]].reduce(math.max), lessThan(0.051), reason: 'step by step');
      await tester.pumpWidget(const SizedBox());
      clock.detach();
      expect(clock.running, isFalse);
    });

    // What rests on a ticker of its own does the same.
    for (final (says, piece, round, at) in [('the jewel on the pass', pass, 36, drift), ('a Shimmer name', name('shimmer'), 4, light)]) {
      testWidgets('$says goes on from where it was last drawn, with no jump', (tester) async {
        final scroll = ScrollController();
        addTearDown(scroll.dispose);
        await tester.pumpWidget(await host(tester, list(scroll, piece)));
        for (var turn = 0; turn < 3; turn++) {
          scroll.jumpTo(300);
          await aSecond(tester);
          final from = at(tester);
          await aSecond(tester);
          expect((at(tester) - from) * round % round, closeTo(1, 0.04), reason: 'in sight it moves by the time');
          scroll.jumpTo(0);
          await aSecond(tester);
          final left = at(tester);
          await aSecond(tester);
          await aSecond(tester);
          expect(at(tester), left, reason: 'out of sight it stands');
          scroll.jumpTo(300);
          await tester.pump(const Duration(microseconds: 16667));
          expect(at(tester), left, reason: 'in sight again it is drawn as it was');
          await tester.pump(const Duration(microseconds: 33334));
          expect((at(tester) - left) * round % round, closeTo(1 / 30, 0.001), reason: 'and goes on by a step');
        }
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('a name covered, its tickers off, taken off: it stops, and moves again at once', (tester) async {
      _countFrames(tester);
      final scroll = ScrollController(), nav = GlobalKey<NavigatorState>(), ticking = ValueNotifier(true);
      addTearDown(scroll.dispose);
      addTearDown(ticking.dispose);
      final piece = name('shimmer');
      await tester.pumpWidget(await host(
        tester,
        ValueListenableBuilder(
          valueListenable: ticking,
          builder: (_, on, child) => TickerMode(enabled: on, child: child!),
          child: Navigator(key: nav, onGenerateRoute: (_) => PageRouteBuilder<void>(pageBuilder: (_, _, _) => Center(child: list(scroll, piece)))),
        ),
      ));
      Future<void> moves(String when) async {
        await tester.pump();
        expect((await aSecond(tester)).frames, inInclusiveRange(28, 32), reason: when);
      }

      Future<void> rests(String when) async {
        await aSecond(tester);
        expect((await aSecond(tester)).frames, 0, reason: when);
      }

      scroll.jumpTo(300);
      await moves('in sight');
      nav.currentState!.push(PageRouteBuilder<void>(pageBuilder: (_, _, _) => const ColoredBox(color: Color(0xFF000000))));
      await rests('covered');
      nav.currentState!.pop();
      await aSecond(tester);
      await moves('uncovered');
      ticking.value = false;
      await rests('its tickers off');
      ticking.value = true;
      await moves('its tickers on');
      // Off and on while it stands out of sight: a step, and it stands again.
      scroll.jumpTo(0);
      await rests('out of sight');
      ticking.value = false;
      await rests('its tickers off out of sight');
      ticking.value = true;
      await rests('its tickers on, still out of sight');
      scroll.jumpTo(300);
      await moves('scrolled into sight');
      // Into sight while its tickers are off: it waits for them.
      scroll.jumpTo(0);
      await rests('out of sight');
      ticking.value = false;
      scroll.jumpTo(300);
      await rests('in sight with its tickers off');
      ticking.value = true;
      await moves('its tickers on');
      // Taken off while it stands, and between two steps: the test fails on a timer still waiting.
      scroll.jumpTo(0);
      await rests('out of sight');
      await tester.pumpWidget(await host(tester, name('rainbow')));
      await moves('another in its place');
      await tester.pump(const Duration(milliseconds: 5));
      await tester.pumpWidget(const SizedBox());
      expect(tester.binding.transientCallbackCount, 0);
    });

    testWidgets('a page over it and gone, tickers off and on, another window in front, a second piece: each moves at once', (tester) async {
      _countFrames(tester);
      addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
      final scroll = ScrollController(), nav = GlobalKey<NavigatorState>();
      addTearDown(scroll.dispose);
      final ticking = ValueNotifier(true), second = ValueNotifier(false);
      addTearDown(ticking.dispose);
      addTearDown(second.dispose);
      await tester.pumpWidget(await host(
        tester,
        ValueListenableBuilder(
          valueListenable: ticking,
          builder: (_, on, child) => TickerMode(enabled: on, child: child!),
          child: Navigator(
            key: nav,
            onGenerateRoute: (_) => PageRouteBuilder<void>(
              pageBuilder: (_, _, _) => Column(children: [
                list(scroll, plate),
                ValueListenableBuilder(valueListenable: second, builder: (_, on, _) => on ? const NameTag('Ana', id: 'galaxy-3-moonfae-uplink', style: TextStyle(fontSize: 15)) : const SizedBox()),
              ]),
            ),
          ),
        ),
      ));
      scroll.jumpTo(300);
      Future<void> moves(String when, [int pieces = 1]) async {
        await tester.pump();
        expect((await aSecond(tester)).drawn, inInclusiveRange(25 * pieces, 31 * pieces), reason: when);
      }

      Future<void> rests(String when) async {
        await aSecond(tester);
        expect((await aSecond(tester)).drawn, 0, reason: when);
      }

      await moves('in sight');
      // A page over it, with the route's own coming and going done.
      nav.currentState!.push(PageRouteBuilder<void>(pageBuilder: (_, _, _) => const ColoredBox(color: Color(0xFF000000))));
      await rests('covered');
      expect((await aSecond(tester)).frames, 0);
      nav.currentState!.pop();
      await tester.pump(const Duration(milliseconds: 400));
      await moves('uncovered');
      // As a tab's page not chosen.
      ticking.value = false;
      await rests('its tickers off');
      ticking.value = true;
      await moves('its tickers on');
      // Out of sight as another window comes in front, and goes.
      scroll.jumpTo(0);
      await rests('out of sight');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await rests('behind another window');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await rests('in front again, still out of sight');
      scroll.jumpTo(300);
      await moves('scrolled into sight');
      // Scrolled into sight while another window is in front: it waits for its own.
      scroll.jumpTo(0);
      await rests('out of sight');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      scroll.jumpTo(300);
      await tester.pump();
      await rests('in sight behind another window');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await moves('in front');
      // Another piece comes while the first is out of sight.
      scroll.jumpTo(0);
      await rests('out of sight');
      second.value = true;
      await moves('the second alone');
      scroll.jumpTo(300);
      await moves('both', 2);
      await tester.pumpWidget(const SizedBox());
      expect(clock.users, 0);
      expect(clock.running, isFalse);
    });
  });

  // plates4 and plates5 (one fault, reported twice): the pictures the worn pieces are kept as were limited to 48 and by
  // nothing else, and stayed for as long as the app ran. A profile card's frame is some eight megabytes at two pixels a
  // point, and one was kept for each card's height.
  group('plates4, plates5: the memory the kept pictures take', () {
    Widget card(double height, {String id = 'star-spine-5-prismatic'}) => CardFrame(id: id, child: SizedBox(width: 320, height: height, child: const ColoredBox(color: Color(0xFF203040))));
    double megabytes() => (FxCache.bytes / (1 << 20) * 10).round() / 10;
    void large(WidgetTester tester) {
      tester.view.physicalSize = const Size(1600, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    /// Twenty people's cards opened one after another, each as high as what is on it.
    Future<void> twenty(WidgetTester tester, GlobalKey key) async {
      for (var i = 0; i < 20; i++) {
        await tester.pumpWidget(await host(tester, RepaintBoundary(key: key, child: Padding(padding: const EdgeInsets.all(140), child: card(500.0 + i * 10)))), duration: const Duration(milliseconds: 50));
      }
    }

    testWidgets('twenty profile cards in the Star Spine, opened one after another', (tester) async {
      large(tester);
      NameTag.debugTime = 3.2;
      final from = FxCache.drawn;
      await twenty(tester, GlobalKey());
      _perf('plates4+plates5', 'megabytes of picture held after twenty profile cards in the Star Spine, 500 to 690 points high, at two pixels a point', megabytes(), 'MB');
      _perf('plates4+plates5', 'pictures held then', FxCache.held, 'pictures');
      expect(FxCache.drawn - from, 20, reason: 'each drawn once');
      expect(megabytes(), inInclusiveRange(8, 32), reason: 'was all twenty of them: the card open, and the few before it');
      await tester.pumpWidget(const SizedBox());
    });

    // More of them in one frame than are kept: each is still drawn once, not once for every copy.
    testWidgets('five such cards on screen at once, two of each', (tester) async {
      large(tester);
      NameTag.debugTime = 3.2;
      Widget cards() => Stack(children: [for (var i = 0; i < 10; i++) card(500.0 + i % 5 * 10)]);
      final from = FxCache.drawn;
      await tester.pumpWidget(await host(tester, cards()));
      _perf('plates4+plates5', 'pictures drawn for five sizes of card shown twice each in one frame', FxCache.drawn - from, 'pictures');
      expect(FxCache.drawn - from, 5);
      // And at the next moment, as they move.
      NameTag.debugTime = 3.5;
      await tester.pump(const Duration(milliseconds: 33));
      expect(FxCache.drawn - from, 10);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a steady screen: a face, a nameplate and a card, a second of them', (tester) async {
      large(tester);
      _countFrames(tester);
      await tester.pumpWidget(await host(
        tester,
        Column(mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < 6; i++)
            const Row(mainAxisSize: MainAxisSize.min, children: [
              DressedFace(size: 40, face: SizedBox.square(dimension: 40), cosmetics: Cosmetics(decoration: 'lotus-5-prismatic')),
              plate,
            ]),
          card(520),
        ]),
      ));
      await tester.pump();
      final s = await aSecond(tester);
      _perf('plates4+plates5', 'pictures drawn in a second for six faces in a Lotus, six nameplates and a card in the Star Spine (four looks)', s.drawn, 'pictures');
      expect(s.drawn, inInclusiveRange(4 * 25, 4 * 31), reason: 'four looks, each once a tick');
      await tester.pumpWidget(const SizedBox());
    });

    for (final (says, away) in [('put away for five minutes', true), ('told by its system that memory is short', false)]) {
      testWidgets('the app $says', (tester) async {
        large(tester);
        PicturesAway.start();
        addTearDown(PicturesAway.stop);
        addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
        NameTag.debugTime = 3.2;
        final key = GlobalKey();
        await twenty(tester, key);
        final before = await shot(tester, key);
        if (away) {
          for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden]) {
            tester.binding.handleAppLifecycleStateChanged(state);
          }
          await tester.pump(const Duration(minutes: 5));
        } else {
          tester.binding.handleMemoryPressure();
        }
        _perf('plates4+plates5', 'megabytes of picture still held with the app $says, after those twenty cards', megabytes(), 'MB');
        expect(FxCache.held, 0, reason: 'was all of them, for as long as the app ran');
        if (away) {
          for (final state in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
            tester.binding.handleAppLifecycleStateChanged(state);
          }
        }
        await tester.pump(const Duration(milliseconds: 50));
        expect(listEquals(await shot(tester, key), before), isTrue, reason: 'the card on screen is as it was');
        // Painted again (something over it moved), it is the same again.
        tester.renderObject(find.descendant(of: find.byKey(const ValueKey('frame-star-spine')), matching: find.byType(CustomPaint))).markNeedsPaint();
        await tester.pump(const Duration(milliseconds: 50));
        expect(listEquals(await shot(tester, key), before), isTrue, reason: 'and as it was where it is painted again');
        await tester.pumpWidget(const SizedBox());
      });
    }
  });

  // plates6: the quill beside "Maya is typing…" (in a chat's row in the list, and over the box to write in) drew the whole
  // window at every refresh for as long as someone typed.
  group('plates6: the typing quill', () {
    const quill = TypingQuill(color: Color(0xFF8080FF));

    for (final hz in [60, 120]) {
      testWidgets('one, a second on a $hz Hz screen', (tester) async {
        _countFrames(tester);
        screenSays(tester, hz.toDouble());
        await tester.pumpWidget(await host(tester, quill));
        await tester.pump();
        final s = await aSecond(tester, hz);
        _perf('plates6', 'frames in one second on a $hz Hz screen, one person typing and nothing else moving', s.frames, 'frames');
        expect(s.frames, inInclusiveRange(25, 32), reason: 'was $hz: it writes thirty steps a second');
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 5));
        expect((await aSecond(tester)).frames, 0);
      });
    }

    testWidgets('two that began a refresh apart: a row in the list and the open chat', (tester) async {
      _countFrames(tester);
      Widget both(bool second) => Column(mainAxisSize: MainAxisSize.min, children: [quill, if (second) quill]);
      await tester.pumpWidget(await host(tester, both(false)));
      await tester.pump(const Duration(microseconds: 16667));
      await tester.pumpWidget(await host(tester, both(true)), duration: const Duration(microseconds: 16667));
      await aSecond(tester);
      final s = await aSecond(tester);
      _perf('plates6', 'frames in one second on a 60 Hz screen, two people typing, the second having begun a refresh after the first', s.frames, 'frames');
      expect(s.frames, inInclusiveRange(25, 32), reason: 'the two step in the same frames');
      await tester.pumpWidget(const SizedBox());
    });

    // An engine's sum for a screen's rate can come to no number, and some say none.
    for (final rate in [0.0, double.infinity, double.nan]) {
      testWidgets('where the screen does not say how fast it is ($rate), it writes on', (tester) async {
        _countFrames(tester);
        screenSays(tester, rate);
        await tester.pumpWidget(await host(tester, quill));
        await tester.pump();
        expect((await aSecond(tester)).frames, inInclusiveRange(28, 32));
        expect((await aSecond(tester, 120)).frames, inInclusiveRange(28, 32));
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('covered, stilled and gone: no frame; behind another window it writes on', (tester) async {
      _countFrames(tester);
      addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
      Future<void> put({bool on = true, bool still = false}) async => tester.pumpWidget(await host(tester, TickerMode(enabled: on, child: quill), still: still));
      await put();
      expect((await aSecond(tester)).frames, greaterThanOrEqualTo(25));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      expect((await aSecond(tester)).frames, greaterThanOrEqualTo(25), reason: 'in sight, if not in use');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await put(on: false);
      await tester.pump(const Duration(milliseconds: 5));
      expect((await aSecond(tester)).frames, 0, reason: 'covered');
      await put();
      expect((await aSecond(tester)).frames, greaterThanOrEqualTo(25));
      await put(still: true);
      await tester.pump(const Duration(milliseconds: 5));
      expect((await aSecond(tester)).frames, 0, reason: 'motion turned down');
      await put();
      expect((await aSecond(tester)).frames, greaterThanOrEqualTo(25));
      // Gone in the middle of a step: the test fails on a timer still waiting.
      await tester.pump(const Duration(milliseconds: 5));
      await tester.pumpWidget(const SizedBox());
      expect(tester.binding.transientCallbackCount, 0);
    });
  });
}
