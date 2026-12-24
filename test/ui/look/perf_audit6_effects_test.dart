import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/accent.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/me/cosmetics.dart';
import 'package:ghost_messaging/ui/look/cosmetics_ui.dart';
import 'package:ghost_messaging/ui/look/fx_cache.dart';
import 'package:ghost_messaging/ui/look/ion_name.dart';
import 'package:ghost_messaging/ui/name_tags/name_tags.dart';
import 'package:glacier/glacier.dart';

// The front-end performance audit of 2026-12-21, batch "effects": what the moving cosmetics cost while they are on
// screen, counted (frames produced, pictures made, tickers alive, a neighbour's repaints), never timed. Each
// measurement prints `PERF|<finding>|<what>|<number>|<unit>`.

void _perf(String id, String what, num n, String unit) => debugPrint('PERF|$id|$what|$n|$unit');

/// Frames really produced: a pump draws one only where something asked for it.
int _frames = 0;
bool _countingFrames = false;
void _countFrames(WidgetTester t) {
  if (_countingFrames) return;
  _countingFrames = true;
  t.binding.addPersistentFrameCallback((_) => _frames++);
}

/// A piece on the clock with nothing to draw: it asks the time as it is painted, which keeps the clock going.
class _Piece extends CustomPainter {
  _Piece() : super(repaint: IonClock.instance);
  @override
  void paint(Canvas canvas, Size size) => IonClock.instance.seconds;
  @override
  bool shouldRepaint(_Piece old) => false;
}

/// Counts how often what shares its picture with a moving piece is painted again.
class _Probe extends CustomPainter {
  int paints = 0;
  @override
  void paint(Canvas canvas, Size size) => paints++;
  @override
  bool shouldRepaint(_Probe old) => false;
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

ByteData _fixture() => ByteData.sublistView(File('test/fixtures/circle-face.png').readAsBytesSync());

int _digest(Uint8List bytes) {
  var h = 0x811c9dc5;
  for (final b in bytes) {
    h = ((h ^ b) * 0x01000193) & 0xffffffff;
  }
  return h;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final art = CosmeticArt.instance;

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

  /// A second of the screen at [hz]: the frames produced and the pictures FxCache made in it.
  Future<({int frames, int drawn})> aSecond(WidgetTester tester, int hz) async {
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
    FxCache.clear();
    art.reset();
  });

  // cosmetics1: every moving piece runs on IonClock, which changes its pieces 30 times a second but, a bare Ticker,
  // asked for a frame at every vsync: 60 or 120 scenes a second sent to the engine, 30 of them different.
  group('cosmetics1: the clock asks for a frame only when its pieces change', () {
    const plate = NameTag('Matt Wisniewski', id: 'galaxy-5-prismatic-uplink', style: TextStyle(fontSize: 15));

    /// Runs the clock, refresh by refresh, to [early] microseconds before one of its own moments.
    Future<void> toItsMoment(WidgetTester tester, {int early = 0}) async {
      final seconds = IonClock.instance.seconds, next = ((seconds * IonClock.fps).round() + 1) / IonClock.fps;
      for (var left = ((next - seconds) * 1e6).round() - early; left > 0; left -= 16667) {
        await tester.pump(Duration(microseconds: left < 16667 ? left : 16667));
      }
    }

    for (final hz in [60, 120]) {
      testWidgets('one moving nameplate, a second at $hz Hz', (tester) async {
        _countFrames(tester);
        screenSays(tester, hz.toDouble());
        await tester.pumpWidget(await host(tester, plate));
        await tester.pump();
        final clock = IonClock.instance;
        expect(clock.users, 1);
        expect(clock.running, isTrue);
        final before = clock.seconds;
        final s = await aSecond(tester, hz);
        _perf('cosmetics1', 'frames produced in one second at $hz Hz, one moving nameplate on screen and nothing else', s.frames, 'frames');
        _perf('cosmetics1', 'pictures of that nameplate made in the same second at $hz Hz (30 is the clock\'s rate)', s.drawn, 'pictures');
        expect(s.drawn, inInclusiveRange(25, 31), reason: 'the plate is still drawn at the clock\'s thirty a second');
        // A frame for each tick and no more: 60 (or 120) before the clock rested between its ticks.
        expect(s.frames, inInclusiveRange(25, 32), reason: 'no frame asked for between two ticks');
        expect(clock.seconds - before, closeTo(1, 0.05), reason: 'the clock keeps the time');
        // The piece gone: the clock stopped, and nothing left waiting (the test fails on a pending timer).
        await tester.pumpWidget(const SizedBox());
        expect(clock.users, 0);
        expect(clock.running, isFalse);
        expect(tester.binding.transientCallbackCount, 0);
      });
    }

    // A screen's refreshes are not a whole number of microseconds apart. At 60 or 120 a second they fall on the clock's
    // own moments, some microseconds to one side or the other; at 59.94 they drift past them, once round in 17 seconds.
    // The clock alone, with one thing on it: how many frames it asks for, and how many times it ticks.
    // On those moments there is no frame but the ticks' own; drifting past them, a tenth of the ticks have one more, where
    // the refresh before the tick's own comes so near the tick that it might be the one.
    for (final (says, hz, seconds, most) in [
      ('a 60 Hz screen, its refreshes 5 microseconds before the clock\'s moments', 60.0, 1, 31),
      ('a 120 Hz screen, its refreshes 5 microseconds before the clock\'s moments', 120.0, 1, 31),
      ('a 59.94 Hz screen, its refreshes drifting past the clock\'s moments, over 17 seconds', 59.94, 17, 35),
    ]) {
      testWidgets('the frames the clock asks for on $says', (tester) async {
        _countFrames(tester);
        screenSays(tester, hz.roundToDouble());
        await tester.pumpWidget(CustomPaint(painter: _Piece()));
        final clock = IonClock.instance;
        var ticks = 0;
        void tick() => ticks++;
        clock
          ..addListener(tick)
          ..attach();
        addTearDown(() => clock.removeListener(tick));
        await tester.pump();
        await toItsMoment(tester, early: 5);
        final f = _frames, n = (hz * seconds).round();
        ticks = 0;
        int at(int i) => (i * 1e6 / hz).floor();
        for (var i = 0; i < n; i++) {
          await tester.pump(Duration(microseconds: at(i + 1) - at(i)));
        }
        _perf('cosmetics1', 'frames a second the clock asks for on $says', ((_frames - f) / seconds * 10).round() / 10, 'frames');
        _perf('cosmetics1', 'ticks a second it makes on $says (30 is its rate)', (ticks / seconds * 10).round() / 10, 'ticks');
        expect(ticks / seconds, closeTo(IonClock.fps, 1), reason: 'the pieces move as before, thirty times a second');
        expect((_frames - f) / seconds, lessThanOrEqualTo(most), reason: 'no frame for a tick that is not due yet');
        clock.detach();
        expect(clock.running, isFalse);
      });
    }

    // A timer is some milliseconds late, more on a busy computer, and one that misses its refresh makes the tick late by
    // another. So the clock asks for a tick's frame as soon as no other is ahead of it, not just before the tick is due.
    testWidgets('the clock asks for its frame with most of a refresh to spare', (tester) async {
      _countFrames(tester);
      await tester.pumpWidget(CustomPaint(painter: _Piece()));
      final clock = IonClock.instance..attach();
      await tester.pump();
      await toItsMoment(tester);
      final f = _frames, s = clock.seconds;
      // Two refreshes of 16.7 ms to the next tick: none asked for between, and 12 ms to spare for the second.
      await tester.binding.delayed(const Duration(milliseconds: 17));
      expect(tester.binding.hasScheduledFrame, isFalse, reason: 'no frame at the refresh between two ticks');
      await tester.binding.delayed(const Duration(milliseconds: 4));
      expect(tester.binding.hasScheduledFrame, isTrue, reason: 'asked for once that refresh has gone by');
      await tester.pump(const Duration(microseconds: 12334));
      expect(_frames - f, 1);
      expect(clock.seconds - s, closeTo(1 / IonClock.fps, 0.0001), reason: 'the tick came with that frame');
      clock.detach();
      expect(clock.running, isFalse);
    });

    // Where it comes too late all the same (a busy computer, a screen slow to start again) the pieces must not move
    // unevenly for it: the clock asks for every refresh again, as it always did, and rests once a second has gone well.
    testWidgets('a clock that woke too late goes a second without a rest', (tester) async {
      _countFrames(tester);
      await tester.pumpWidget(CustomPaint(painter: _Piece()));
      final clock = IonClock.instance..attach();
      var ticks = 0;
      void tick() => ticks++;
      clock.addListener(tick);
      addTearDown(() => clock.removeListener(tick));
      await tester.pump();
      await toItsMoment(tester);
      await tester.pump(const Duration(milliseconds: 50)); // the refresh it rested for went by at 33.3
      ticks = 0;
      final busy = await aSecond(tester, 60);
      expect(busy.frames, inInclusiveRange(58, 60), reason: 'a frame at every refresh');
      expect(ticks, inInclusiveRange(29, 31));
      ticks = 0;
      final calm = await aSecond(tester, 60);
      expect(calm.frames, inInclusiveRange(29, 32), reason: 'resting again');
      expect(ticks, inInclusiveRange(29, 31));
      clock.detach();
      expect(clock.running, isFalse);
    });

    // Without its rate there is no telling which refresh is the tick's. Nor with one that is no number, as the engine's
    // sum for a Mac's screen can come to: counted with, it threw in the clock's tick, and every piece stood still for good.
    for (final rate in [0.0, double.infinity, double.nan]) {
      testWidgets('where the screen does not say how fast it is ($rate), the clock asks for every refresh', (tester) async {
        _countFrames(tester);
        screenSays(tester, rate);
        await tester.pumpWidget(await host(tester, plate));
        await tester.pump();
        final s = await aSecond(tester, 60);
        expect(s.frames, 60);
        expect(s.drawn, inInclusiveRange(25, 31));
        await tester.pumpWidget(const SizedBox());
        expect(IonClock.instance.running, isFalse);
      });
    }

    testWidgets('behind another window and back in front, the clock goes on and the plate is drawn again', (tester) async {
      _countFrames(tester);
      addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
      await tester.pumpWidget(await host(tester, plate));
      await tester.pump();
      final clock = IonClock.instance;
      await aSecond(tester, 60);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      expect(clock.running, isFalse);
      final held = clock.seconds;
      final behind = await aSecond(tester, 60);
      expect(behind.frames, lessThanOrEqualTo(1), reason: 'at most the frame already asked for as it stopped');
      expect(behind.drawn, 0);
      expect(clock.seconds, held);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(clock.running, isTrue);
      final front = await aSecond(tester, 60);
      expect(front.drawn, inInclusiveRange(25, 31), reason: 'moving again once in front');
      expect(clock.seconds, greaterThan(held + 0.9));
      expect(clock.seconds, lessThan(held + 1.1), reason: 'on from where it stopped');
      // A second piece joining and the first leaving, mid-flight: still one clock, still ticking.
      await tester.pumpWidget(await host(tester, const Column(mainAxisSize: MainAxisSize.min, children: [plate, NameTag('Ana', id: 'galaxy-3-moonfae-uplink', style: TextStyle(fontSize: 15))])));
      expect(clock.users, 2);
      final two = await aSecond(tester, 60);
      expect(two.drawn, inInclusiveRange(50, 62), reason: 'two looks, each thirty a second');
      await tester.pumpWidget(const SizedBox());
      expect(clock.users, 0);
      expect(clock.running, isFalse);
      // And a piece shown after the clock has stopped once starts it again.
      await tester.pumpWidget(await host(tester, plate));
      await tester.pump();
      expect(clock.running, isTrue);
      final again = await aSecond(tester, 60);
      expect(again.drawn, inInclusiveRange(25, 31), reason: 'a clock stopped between ticks starts again');
      await tester.pumpWidget(const SizedBox());
    });
  });

  // cosmetics2 and lens-timers1 (one fault, reported twice): the six texture name effects have no art in the build, so
  // they draw a two-colour gradient that never changes, yet ran a controller at the screen's rate for it; and every
  // plain name made a controller and ticker it never used. cosmetics3: a name that does move (Shimmer, Rainbow), an
  // art decoration and a decoration's stand-in had no layer of their own, so the row they sit in was recorded again at
  // every frame.
  group('cosmetics2, lens-timers1, cosmetics3: name effects', () {
    const style = TextStyle(fontSize: 24);
    Widget name(String id) => NameEffectText('Finch', id: id, style: style);

    /// [piece] beside a probe under one RepaintBoundary, as a name is beside a message's words in its row.
    Widget row(GlobalKey key, _Probe probe, Widget piece) => RepaintBoundary(
          key: key,
          child: Row(mainAxisSize: MainAxisSize.min, children: [CustomPaint(size: const Size(10, 10), painter: probe), piece]),
        );

    Future<({int tickers, int frames, int beside})> measure(WidgetTester tester, Widget piece, {bool still = false, GlobalKey? key, Future<void> Function()? ready}) async {
      _countFrames(tester);
      final probe = _Probe();
      await tester.pumpWidget(await host(tester, row(key ?? GlobalKey(), probe, piece), still: still));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      await ready?.call();
      final tickers = tester.binding.transientCallbackCount;
      final f = _frames, p = probe.paints;
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(microseconds: 16667));
      }
      return (tickers: tickers, frames: _frames - f, beside: probe.paints - p);
    }

    bool hasTexture(WidgetTester t) {
      final mask = t.widget<ShaderMask>(find.byType(ShaderMask));
      final shader = mask.shaderCallback(const Rect.fromLTWH(0, 0, 100, 30));
      final texture = shader is ui.ImageShader;
      shader.dispose();
      return texture;
    }

    Future<void> until(WidgetTester t, bool Function() ready) async {
      for (var i = 0; i < 300 && !ready(); i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 20));
      }
      expect(ready(), isTrue);
    }

    testWidgets('a texture name with no art in the build (Flame): a still picture', (tester) async {
      _assets(tester, (key) async => null);
      final key = GlobalKey();
      final m = await measure(tester, name('flame'), key: key);
      _perf('cosmetics2+lens-timers1', 'tickers running for one Flame name, whose picture never changes', m.tickers, 'tickers');
      _perf('cosmetics2+lens-timers1', 'frames produced in one second at 60 Hz by one Flame name', m.frames, 'frames');
      _perf('cosmetics2+lens-timers1', 'times the rest of its row was painted again in that second', m.beside, 'paints');
      // Was 1 ticker, 60 frames and 60 paints of the row, for a picture that never changes.
      expect(m.tickers, 0, reason: 'nothing runs for a still picture');
      expect(m.frames, 0, reason: 'a still picture asks for no frame');
      expect(m.beside, 0);
      // What it draws: the piece's two colours across the name, the same before and after.
      final flame = CosmeticCatalog.find(CosmeticKind.name, 'flame')!;
      final drawn = await shot(tester, key);
      final other = GlobalKey();
      await tester.pumpWidget(await host(
        tester,
        row(
          other,
          _Probe(),
          ShaderMask(
            blendMode: BlendMode.srcIn,
            shaderCallback: (rect) => LinearGradient(colors: [flame.accent, flame.second ?? flame.accent]).createShader(rect),
            child: Text('Finch', maxLines: 1, overflow: TextOverflow.ellipsis, style: style.copyWith(color: const Color(0xFFFFFFFF))),
          ),
        ),
      ));
      final wanted = await shot(tester, other);
      expect(drawn.any((b) => b != 0), isTrue, reason: 'something is drawn');
      expect(listEquals(drawn, wanted), isTrue, reason: 'the name in its two colours, pixel for pixel');
      debugPrint('PIXELS|flame|${drawn.length} bytes|${_digest(drawn)}');
      await tester.pumpWidget(const SizedBox());
    });

    for (final id in ['shimmer', 'rainbow']) {
      testWidgets('a name that does move ($id) keeps moving, on its own layer', (tester) async {
        final key = GlobalKey();
        final m = await measure(tester, name(id), key: key);
        _perf('cosmetics3', 'frames produced in one second at 60 Hz by one $id name (it moves, in thirty steps)', m.frames, 'frames');
        _perf('cosmetics3', 'times the rest of its row was painted again in that second, one $id name in it', m.beside, 'paints');
        expect(m.frames, inInclusiveRange(28, 32), reason: 'was 60: its ticker rests between its steps (batch "plates")');
        expect(m.beside, 0, reason: 'was 60: the name repaints itself, not the row it is in');
        // It is seen to move: the row's picture a quarter of a second on is another.
        final a = await shot(tester, key);
        await tester.pump(const Duration(milliseconds: 250));
        final b = await shot(tester, key);
        expect(listEquals(a, b), isFalse, reason: '$id still moves on screen');
        // And stands still, started at its first moment, under reduced motion.
        final stillKey = GlobalKey();
        final still = await measure(tester, name(id), still: true, key: stillKey);
        expect(still.tickers, 0);
        expect(still.frames, 0);
        final stood = await shot(tester, stillKey);
        debugPrint('PIXELS|$id still|${_digest(stood)}');
        // On its own layer it is the same picture: at its first moment, moving, it is the still one pixel for pixel.
        final firstKey = GlobalKey();
        await tester.pumpWidget(await host(tester, row(firstKey, _Probe(), name(id))));
        expect(tester.binding.transientCallbackCount, 1);
        expect(listEquals(await shot(tester, firstKey), stood), isTrue, reason: '$id drawn on its own layer as it was without one');
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('a texture name whose art is in the build slides, and stops when the art goes', (tester) async {
      final flame = CosmeticCatalog.find(CosmeticKind.name, 'flame')!;
      _assets(tester, (key) async => key == flame.asset ? _fixture() : null);
      final key = GlobalKey();
      final withArt = await measure(tester, name('flame'), key: key, ready: () => until(tester, () => hasTexture(tester)));
      _perf('cosmetics2+lens-timers1', 'frames produced in one second at 60 Hz by a texture name whose art has arrived (it slides, in thirty steps)', withArt.frames, 'frames');
      expect(withArt.frames, inInclusiveRange(28, 32), reason: 'art that arrives after the name is shown starts sliding');
      final a = await shot(tester, key);
      await tester.pump(const Duration(milliseconds: 500));
      final b = await shot(tester, key);
      expect(listEquals(a, b), isFalse, reason: 'the texture is seen sliding along the name');
      // Another texture piece, with no art: the old picture gone, its own two colours, nothing left running.
      final gone = await measure(tester, name('galaxy'), key: key);
      expect(hasTexture(tester), isFalse);
      _perf('cosmetics2+lens-timers1', 'tickers running after that name changes to a texture piece with no art', gone.tickers, 'tickers');
      expect(gone.tickers, 0, reason: 'was 1: the old art gone, nothing is left sliding');
      expect(gone.frames, 0);
      // Reduced motion: the art is shown, and stands still.
      final still = await measure(tester, name('flame'), still: true, ready: () => until(tester, () => hasTexture(tester)));
      expect(still.tickers, 0);
      expect(still.frames, 0);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('thirty plain names, a chat\'s message heads with no effect', (tester) async {
      var tickers = 0, controllers = 0;
      void made(ObjectEvent e) {
        if (e is! ObjectCreated) return;
        if (e.object is Ticker) tickers++;
        if (e.object is AnimationController) controllers++;
      }

      FlutterMemoryAllocations.instance.addListener(made);
      addTearDown(() => FlutterMemoryAllocations.instance.removeListener(made));
      await tester.pumpWidget(await host(tester, Column(mainAxisSize: MainAxisSize.min, children: [for (var i = 0; i < 30; i++) NameEffectText('Person $i', id: '', style: const TextStyle(fontSize: 14))])));
      await tester.pump();
      _perf('cosmetics2+lens-timers1', 'tickers made for 30 names with no effect', tickers, 'tickers');
      _perf('cosmetics2+lens-timers1', 'animation controllers made for 30 names with no effect', controllers, 'controllers');
      // Was 30 of each: one made for every name, used by none.
      expect(tickers, 0);
      expect(controllers, 0);
      expect(find.text('Person 7'), findsOneWidget);
      // A name given an effect later still gets its motion.
      await tester.pumpWidget(await host(tester, name('shimmer')));
      expect(tester.binding.transientCallbackCount, 1);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('an art decoration round a face (Crystal Valley, 24 frames a second)', (tester) async {
      final piece = CosmeticCatalog.find(CosmeticKind.decoration, CosmeticCatalog.crystalValley)!;
      art.reset({piece.asset, piece.animated});
      final probe = _Probe();
      await tester.pumpWidget(await host(
        tester,
        row(GlobalKey(), probe, const Padding(padding: EdgeInsets.all(20), child: DressedFace(size: 40, face: SizedBox.square(dimension: 40), cosmetics: Cosmetics(decoration: CosmeticCatalog.crystalValley)))),
      ));
      final image = find.byKey(const ValueKey('decoration-crystal-valley'));
      expect((tester.widget<Image>(image).image as AssetImage).assetName, piece.animated);
      expect(tester.getSize(image), const Size.square(40 * 512 / 360), reason: 'the art still reaches past the face');
      // An animated WebP does not play under a test's clock: each of its frames is the picture asking to be painted.
      final before = probe.paints;
      for (var i = 0; i < 24; i++) {
        tester.renderObject(image).markNeedsPaint();
        await tester.pump(const Duration(milliseconds: 42));
      }
      _perf('cosmetics3', 'times the rest of the row was painted again in one second of a Crystal Valley decoration (24 frames)', probe.paints - before, 'paints');
      expect(probe.paints - before, 0, reason: 'was 24: the art repaints itself, not the row it is in');
      await tester.pumpWidget(const SizedBox());
    });

    // The boundary is for art that plays: a decoration whose art only stands still (the Space Station) has no layer of its
    // own for every face that wears it. And art held still and set going again stays the one picture, never taken out of
    // the tree and put back (the old one is shown until the new one is read).
    testWidgets('still art has no layer of its own, and art held still is the same picture still', (tester) async {
      Widget dressed(String id) => DressedFace(size: 40, face: const SizedBox.square(dimension: 40), cosmetics: Cosmetics(decoration: id));
      Finder boundary() => find.descendant(of: find.byType(DressedFace), matching: find.byType(RepaintBoundary));
      final station = CosmeticCatalog.find(CosmeticKind.decoration, 'space-station')!;
      final valley = CosmeticCatalog.find(CosmeticKind.decoration, CosmeticCatalog.crystalValley)!;
      art.reset({station.asset, valley.asset, valley.animated});
      await tester.pumpWidget(await host(tester, dressed(station.id)));
      expect(find.byKey(const ValueKey('decoration-space-station')), findsOneWidget);
      expect(boundary(), findsNothing);
      await tester.pumpWidget(await host(tester, dressed(valley.id)));
      final image = find.byKey(const ValueKey('decoration-crystal-valley'));
      String shown() => (tester.widget<Image>(image).image as AssetImage).assetName;
      expect(shown(), valley.animated);
      expect(boundary(), findsOneWidget);
      final playing = tester.element(image);
      await tester.pumpWidget(await host(tester, dressed(valley.id), still: true));
      expect(shown(), valley.asset, reason: 'held still: its still art');
      expect(tester.element(image), same(playing), reason: 'the same picture in the tree, showing the old art until the new is read');
      await tester.pumpWidget(await host(tester, dressed(valley.id)));
      expect(shown(), valley.animated);
      expect(tester.element(image), same(playing));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a decoration\'s stand-in, its sparks turning', (tester) async {
      final key = GlobalKey();
      final m = await measure(
        tester,
        const Padding(padding: EdgeInsets.all(20), child: DressedFace(size: 40, face: SizedBox.square(dimension: 40), cosmetics: Cosmetics(decoration: 'space-station'))),
        key: key,
      );
      _perf('cosmetics3', 'times the rest of the row was painted again in one second at 60 Hz beside a decoration\'s stand-in', m.beside, 'paints');
      expect(m.beside, 0, reason: 'was 60: the sparks repaint themselves, not the row they are in');
      expect(m.tickers, 1);
      expect(m.frames, 60);
      expect(find.descendant(of: find.byKey(const ValueKey('decoration-space-station')), matching: find.byType(CustomPaint)), findsOneWidget);
      final a = await shot(tester, key);
      await tester.pump(const Duration(milliseconds: 500));
      final b = await shot(tester, key);
      expect(listEquals(a, b), isFalse, reason: 'the sparks are seen turning');
      await tester.pumpWidget(const SizedBox());
    });
  });

  // cosmetics5: a Lotus or Orbit piece is drawn in two passes, behind the face (or name) and over it. Below level 4
  // nothing of it is behind, yet the behind pass recorded an empty picture and made a texture of it at every tick; and
  // so did the Star Spine's round a profile card, at every level.
  group('cosmetics5: a pass that draws nothing is not drawn', () {
    Widget face(String id) => Padding(padding: const EdgeInsets.all(30), child: DressedFace(size: 40, face: const SizedBox.square(dimension: 40), cosmetics: Cosmetics(decoration: id)));
    Widget plate(String id) => NameTag('Ana', id: id, style: const TextStyle(fontSize: 15));

    // Two pictures a moment for each, before; one now where nothing of the piece is behind (levels 1 to 3).
    for (final (says, id, piece, passes) in [
      ('Lotus frame, level 1', 'lotus-1-prismatic', face('lotus-1-prismatic'), 1),
      ('Lotus frame, level 3', 'lotus-3-moonfae', face('lotus-3-moonfae'), 1),
      ('Orbit frame, level 1', 'orbit-1-prismatic', face('orbit-1-prismatic'), 1),
      ('Orbit plate, level 1', 'orbit-1-prismatic', plate('orbit-1-prismatic'), 1),
      ('Orbit plate, level 3', 'orbit-3-moonfae', plate('orbit-3-moonfae'), 1),
      ('Lotus frame, level 5', 'lotus-5-moonfae', face('lotus-5-moonfae'), 2),
      ('Lotus frame, level 4', 'lotus-4-prismatic', face('lotus-4-prismatic'), 2),
      ('Lotus frame, before it is bought', 'lotus', face('lotus'), 2),
      ('Orbit frame, level 4', 'orbit-4-prismatic', face('orbit-4-prismatic'), 2),
      ('Orbit plate, level 4', 'orbit-4-prismatic', plate('orbit-4-prismatic'), 2),
    ]) {
      testWidgets('$says ($id): pictures made a moment', (tester) async {
        NameTag.debugTime = 1.0;
        FxCache.clear();
        final start = FxCache.drawn;
        await tester.pumpWidget(await host(tester, piece));
        final first = FxCache.drawn - start;
        NameTag.debugTime = 1.5;
        await tester.pump();
        final next = FxCache.drawn - start - first;
        _perf('cosmetics5', 'pictures made each moment for $says', next, 'pictures');
        expect(next, first, reason: 'each moment the same passes');
        expect(next, passes, reason: passes == 1 ? 'the empty pass behind is not drawn' : 'both passes are drawn, as before');
        await tester.pumpWidget(const SizedBox());
      });
    }

    for (final (says, piece, key) in [
      ('a face in the Lotus frame at level 1', face('lotus-1-prismatic'), 'lotus'),
      ('a name on the Orbit plate at level 1', plate('orbit-1-prismatic'), 'orbit'),
    ]) {
      testWidgets('$says, a second on the clock', (tester) async {
        _countFrames(tester);
        await tester.pumpWidget(await host(tester, piece));
        await tester.pump();
        final clock = IonClock.instance;
        final s = await aSecond(tester, 60);
        _perf('cosmetics5', 'pictures made in one second for $says', s.drawn, 'pictures');
        _perf('cosmetics5', 'pieces on the clock for $says', clock.users, 'pieces');
        expect(clock.running, isTrue);
        // Was 60 pictures a second (the Lotus face's two passes each on the clock): the front pass alone now.
        expect(s.drawn, inInclusiveRange(25, 31));
        expect(clock.users, 1);
        if (key == 'lotus') {
          expect(find.byKey(const ValueKey('decoration-behind-lotus')), findsOneWidget);
          expect(find.byKey(const ValueKey('decoration-lotus')), findsOneWidget);
          expect(tester.getSize(find.byKey(const ValueKey('decoration-behind-lotus'))), tester.getSize(find.byKey(const ValueKey('decoration-lotus'))));
        }
        await tester.pumpWidget(const SizedBox());
        expect(clock.users, 0);
      });
    }

    // The Star Spine, the coded frame round a whole profile card: the largest of these pictures by far, and none of it
    // behind the card at any level (its wings are laid over the card and cut at its edge). Two pictures a moment, before.
    Widget card(String id) => CardFrame(id: id, child: const SizedBox(width: 320, height: 480));
    for (final id in ['star-spine-1-prismatic', 'star-spine-3-moonfae', 'star-spine-5-prismatic', 'star-spine-5-moonfae']) {
      testWidgets('a profile card in the Star Spine ($id): pictures made a moment, and their size', (tester) async {
        var bytes = 0;
        void made(ObjectEvent e) {
          if (e is! ObjectCreated) return;
          if (e.object case final ui.Image i) bytes += i.width * i.height * 4;
        }

        NameTag.debugTime = 3.2;
        FxCache.clear();
        final start = FxCache.drawn;
        final key = GlobalKey();
        await tester.pumpWidget(await host(tester, RepaintBoundary(key: key, child: Padding(padding: const EdgeInsets.all(40), child: card(id)))));
        final first = FxCache.drawn - start;
        debugPrint('PIXELS|$id|${_digest(await shot(tester, key))}');
        FlutterMemoryAllocations.instance.addListener(made);
        addTearDown(() => FlutterMemoryAllocations.instance.removeListener(made));
        NameTag.debugTime = 3.5;
        await tester.pump();
        final next = FxCache.drawn - start - first;
        _perf('cosmetics5', 'pictures made each moment for a profile card in the $id frame', next, 'pictures');
        _perf('cosmetics5', 'megabytes of picture made in a second (30 moments) for a 320 by 480 profile card in the $id frame, at 2 pixels a point', (bytes * IonClock.fps / 1e6).round(), 'MB');
        expect(next, first, reason: 'each moment the same passes');
        expect(next, 1, reason: 'the empty pass behind the card is not drawn');
        expect(tester.getSize(find.byKey(const ValueKey('frame-behind-star-spine'))), const Size(320, 480), reason: 'its room is kept');
        FlutterMemoryAllocations.instance.removeListener(made);
        await tester.pumpWidget(const SizedBox());
      });
    }

    // What says a pass is empty is found from the drawing itself; this holds it to the pixels, for every level and
    // both wings, still and at several moments.
    testWidgets('the pass behind is said to be empty exactly where it draws nothing', (tester) async {
      Future<bool> empty(CustomPainter painter, Size size) async => (await tester.runAsync(() async {
            const pad = 120.0;
            final recorder = ui.PictureRecorder();
            final canvas = Canvas(recorder)..translate(pad, pad);
            painter.paint(canvas, size);
            final picture = recorder.endRecording();
            final image = await picture.toImage((size.width + 2 * pad).ceil(), (size.height + 2 * pad).ceil());
            final bytes = (await image.toByteData())!.buffer.asUint8List();
            image.dispose();
            picture.dispose();
            return bytes.every((b) => b == 0);
          }))!;
      for (final wings in ['prismatic', 'moonfae']) {
        for (var lv = 1; lv <= 5; lv++) {
          final lotus = 'lotus-$lv-$wings', orbit = 'orbit-$lv-$wings';
          for (final t in <double?>[null, 0, 1.3, 3.2]) {
            expect(await empty(AvatarFramePainter(lotusFrameOf(lotus), behind: true, t: t), const Size.square(200)), !lotusDrawsBehind(lotus), reason: 'Lotus frame $lotus at $t');
            expect(await empty(AvatarFramePainter(orbitFrameOf(orbit), behind: true, t: t), const Size.square(200)), !lotusDrawsBehind(orbit), reason: 'Orbit frame $orbit at $t');
            expect(await empty(ProfileFramePainter(orbitPlateOf(orbit), behind: true, t: t), const Size(300, 220)), !orbitPlateDrawsBehind(orbit), reason: 'Orbit plate $orbit at $t');
          }
          expect(lotusDrawsBehind(lotus), lv >= 4, reason: lotus);
          expect(lotusDrawsBehind(orbit), lv >= 4, reason: 'Orbit frame $orbit');
          expect(orbitPlateDrawsBehind(orbit), lv >= 4, reason: 'Orbit plate $orbit');
          final spine = 'star-spine-$lv-$wings';
          for (final t in <double?>[null, 0, 1.3, 3.2]) {
            expect(await empty(ProfileFramePainter(starSpineOf(spine), behind: true, t: t), const Size(300, 420)), !cardFrameDrawsBehind(spine), reason: 'Star Spine $spine at $t');
          }
          expect(cardFrameDrawsBehind(spine), isFalse, reason: spine);
          expect(await empty(ProfileFramePainter(starSpineOf(spine), behind: false, t: 0), const Size(300, 420)), isFalse, reason: '$spine is drawn over the card');
        }
      }
      expect(cardFrameDrawsBehind('star-spine'), isFalse);
      // Shown before it is bought, a piece is at its top level: both passes.
      expect(lotusDrawsBehind('lotus'), isTrue);
      expect(lotusDrawsBehind('orbit'), isTrue);
    });

    // A level bought while the face is on screen: the pass behind starts to be drawn, and joins the clock.
    testWidgets('a frame taken from level 3 to level 4 gains its pass behind, and back', (tester) async {
      _countFrames(tester);
      final clock = IonClock.instance;
      await tester.pumpWidget(await host(tester, face('lotus-3-prismatic')));
      await tester.pump();
      expect(clock.users, 1);
      expect((await aSecond(tester, 60)).drawn, inInclusiveRange(25, 31));
      await tester.pumpWidget(await host(tester, face('lotus-4-prismatic')));
      await tester.pump();
      expect(clock.users, 2);
      expect((await aSecond(tester, 60)).drawn, inInclusiveRange(50, 62), reason: 'the wings behind the face are drawn and move');
      await tester.pumpWidget(await host(tester, face('lotus-2-prismatic')));
      await tester.pump();
      expect(clock.users, 1);
      expect((await aSecond(tester, 60)).drawn, inInclusiveRange(25, 31));
      // Where motion is unwelcome nothing is on the clock, and nothing is taken off it that was never put on.
      await tester.pumpWidget(await host(tester, face('lotus-2-prismatic'), still: true));
      await tester.pump();
      expect(clock.users, 0);
      await tester.pumpWidget(await host(tester, face('lotus-5-prismatic'), still: true));
      await tester.pump();
      expect(clock.users, 0);
      await tester.pumpWidget(const SizedBox());
      expect(clock.users, 0);
      expect(clock.running, isFalse);
    });

    testWidgets('a profile card in the Star Spine is drawn as with its pass behind painted', (tester) async {
      for (final id in ['star-spine-1-moonfae', 'star-spine-3-prismatic', 'star-spine-5-moonfae']) {
        NameTag.debugTime = 3.2;
        FxCache.clear();
        final key = GlobalKey(), wanted = GlobalKey();
        const body = SizedBox(width: 160, height: 220, child: ColoredBox(color: Color(0xFF203040)));
        Widget framed(GlobalKey k, Widget child) => RepaintBoundary(key: k, child: Padding(padding: const EdgeInsets.all(70), child: child));
        await tester.pumpWidget(await host(
          tester,
          Row(mainAxisSize: MainAxisSize.min, children: [
            framed(key, CardFrame(id: id, child: body)),
            framed(
              wanted,
              Stack(clipBehavior: Clip.none, children: [
                Positioned.fill(child: CustomPaint(painter: ProfileFramePainter(starSpineOf(id), behind: true, t: 3.2))),
                body,
                Positioned.fill(child: CodedCardFrame(id: id, behind: false)),
              ]),
            ),
          ]),
        ));
        final drawn = await shot(tester, key), both = await shot(tester, wanted);
        expect(drawn.any((b) => b != 0), isTrue, reason: id);
        expect(listEquals(drawn, both), isTrue, reason: '$id: pixel for pixel what its two passes draw');
      }
      await tester.pumpWidget(const SizedBox());
    });

    // The whole piece is the picture it was: with the pass behind painted in full under it, not a pixel differs.
    testWidgets('a face in its frame below level 4 is drawn as with its pass behind painted', (tester) async {
      for (final id in ['lotus-1-prismatic', 'lotus-2-moonfae', 'lotus-3-moonfae', 'orbit-1-moonfae', 'orbit-3-prismatic']) {
        NameTag.debugTime = 3.2;
        FxCache.clear();
        final key = GlobalKey(), wanted = GlobalKey();
        final frame = isOrbitFrame(id) ? orbitFrameOf(id) : lotusFrameOf(id);
        Widget past(Widget child) => Positioned.fill(child: OverflowBox(maxWidth: double.infinity, maxHeight: double.infinity, child: child));
        await tester.pumpWidget(await host(
          tester,
          Row(mainAxisSize: MainAxisSize.min, children: [
            RepaintBoundary(key: key, child: face(id)),
            RepaintBoundary(
              key: wanted,
              child: Padding(
                padding: const EdgeInsets.all(30),
                child: SizedBox.square(
                  dimension: 40,
                  child: Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
                    past(CustomPaint(size: const Size.square(40 * AvatarFramePainter.box), painter: AvatarFramePainter(frame, behind: true, t: 3.2))),
                    const SizedBox.square(dimension: 40),
                    past(LotusDecoration(id: id, face: 40, behind: false)),
                  ]),
                ),
              ),
            ),
          ]),
        ));
        final drawn = await shot(tester, key), both = await shot(tester, wanted);
        expect(drawn.any((b) => b != 0), isTrue, reason: id);
        expect(listEquals(drawn, both), isTrue, reason: '$id: pixel for pixel what its two passes draw');
      }
      await tester.pumpWidget(const SizedBox());
    });
  });
}
