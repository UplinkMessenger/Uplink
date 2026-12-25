// How cosmetics are drawn while their pictures load, are missing or are swapped (lib/ui/look/shader_cosmetics.dart). An
// older picture must never land on a newer card, and every decoded image must be released.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/cosmetics.dart';
import 'package:ghost_messaging/ui/look/cosmetics_ui.dart';
import 'package:ghost_messaging/ui/look/ion_name.dart';
import 'package:ghost_messaging/ui/look/shader_cosmetics.dart';

import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';

Finder _key(String name) => find.byKey(ValueKey(name));

/// Use a real image as the texture for a catalog whose optional art is not
/// distributed in this build. Leave other asset names missing.
ByteData _fixture() => ByteData.sublistView(File('test/fixtures/circle-face.png').readAsBytesSync());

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

Future<void> _show(WidgetTester t, Widget child, {bool still = false}) async {
  await t.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: MediaQueryData(disableAnimations: still),
        child: Center(child: child),
      ),
    ),
  );
}

Future<void> _until(WidgetTester t, bool Function() ready) async {
  for (var i = 0; i < 300 && !ready(); i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump(const Duration(milliseconds: 20));
  }
  expect(ready(), isTrue);
}

/// Keep track of decoded image handles so replacement and disposal can be
/// checked without depending on a particular painter implementation.
List<ui.Image> _decoded() {
  final before = ui.Image.onCreate;
  final found = <ui.Image>[];
  ui.Image.onCreate = (image) {
    before?.call(image);
    found.add(image);
  };
  addTearDown(() => ui.Image.onCreate = before);
  return found;
}

void main() {
  final art = CosmeticArt.instance;
  const embers = Cosmetic(CosmeticKind.effect, 'embers', 'Embers', Color(0xFFFF812D));
  const frame = Cosmetic(CosmeticKind.frame, 'new-frame', 'New frame', Color(0xFF66ABCC));
  setUp(() {
    CosmeticCatalog.testPieces = [embers, frame];
    art.reset({});
  });

  tearDown(() {
    CosmeticCatalog.testPieces = [];
    art.reset();
  });

  Widget label(String id) => NameEffectText('Finch', id: id, style: const TextStyle(fontSize: 24));
  Widget card(String id) => CardFrame(id: id, child: const SizedBox(width: 230, height: 310));
  bool hasTexture(WidgetTester t) {
    final mask = t.widget<ShaderMask>(find.byType(ShaderMask));
    final shader = mask.shaderCallback(const Rect.fromLTWH(0, 0, 100, 30));
    final texture = shader is ui.ImageShader;
    shader.dispose();
    return texture;
  }

  testWidgets('a missing texture shows its own colors, never the previous name texture', (t) async {
    final flame = CosmeticCatalog.find(CosmeticKind.name, 'flame')!;
    _assets(t, (key) async => key == flame.asset ? _fixture() : null);
    final decoded = _decoded();
    await _show(t, label('flame'));
    await _until(t, () => hasTexture(t));
    expect(decoded.single.debugDisposed, isFalse);
    await _show(t, label('galaxy'));
    await t.pump(const Duration(milliseconds: 80));
    expect(hasTexture(t), isFalse);
    expect(decoded.single.debugDisposed, isTrue);
  });

  testWidgets('a name texture that finishes after the widget disappears is released', (t) async {
    final pending = Completer<ByteData>();
    _assets(t, (key) => pending.future);
    final decoded = _decoded();
    await _show(t, label('flame'));
    await t.pumpWidget(const SizedBox());
    pending.complete(_fixture());
    await _until(t, () => decoded.isNotEmpty);
    expect(decoded.single.debugDisposed, isTrue);
  });

  testWidgets('dropping a loaded name texture releases the image even if animation was off', (t) async {
    _assets(t, (key) async => _fixture());
    final decoded = _decoded();
    await _show(t, label('flame'), still: true);
    await _until(t, () => hasTexture(t));
    await t.pumpWidget(const SizedBox());
    expect(decoded.single.debugDisposed, isTrue);
  });

  testWidgets('a missing profile frame cannot repaint an earlier frame over a different card', (t) async {
    final station = CosmeticCatalog.find(CosmeticKind.frame, 'space-station')!;
    art.reset({station.asset, frame.asset});
    final decoded = _decoded();
    await _show(t, card(station.id));
    await _until(t, () => _key('frame-space-station').evaluate().isNotEmpty);
    await _show(t, card(station.id));
    expect(decoded.single.debugDisposed, isFalse);
    expect(_key('frame-space-station'), findsOneWidget);
    await _show(t, card(frame.id));
    await t.pump();
    expect(_key('frame-new-frame'), findsNothing);
    expect(decoded.single.debugDisposed, isTrue);
    expect(t.takeException(), isNull);
  });

  testWidgets('a late frame cannot cover a card that no longer wears one', (t) async {
    final pending = Completer<ByteData>();
    _assets(t, (key) => pending.future);
    art.reset({frame.asset});
    final decoded = _decoded();
    await _show(t, card(frame.id));
    await _show(t, card(''));
    pending.complete(_fixture());
    await _until(t, () => decoded.isNotEmpty);
    expect(_key('frame-new-frame'), findsNothing);
    expect(decoded.single.debugDisposed, isTrue);
  });

  testWidgets('profile frame images are released when the card goes away', (t) async {
    final station = CosmeticCatalog.find(CosmeticKind.frame, 'space-station')!;
    art.reset({station.asset});
    final decoded = _decoded();
    await _show(t, card(station.id));
    await _until(t, () => _key('frame-space-station').evaluate().isNotEmpty);
    await t.pumpWidget(const SizedBox());
    expect(decoded.single.debugDisposed, isTrue);
  });

  testWidgets('fallback sparks and embers repaint as they move and stop with reduced motion', (t) async {
    const preview = SizedBox(
      width: 240,
      height: 315,
      child: Stack(
        children: [
          Center(
            child: DressedFace(
              face: SizedBox.square(dimension: 80),
              size: 80,
              cosmetics: Cosmetics(decoration: 'space-station'),
            ),
          ),
          Positioned.fill(child: ProfileEffectLayer(id: 'embers')),
        ],
      ),
    );
    await _show(t, preview);
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    final sparks = find.descendant(of: _key('decoration-space-station'), matching: find.byType(CustomPaint));
    final dust = find.descendant(of: _key('effect-embers'), matching: find.byType(CustomPaint));
    expect(t.getSize(sparks).width, closeTo(80 + 2 * DressedFace.spill(80), 0.01));
    expect(t.getSize(dust), const Size(240, 315));
    expect(t.binding.transientCallbackCount, greaterThan(0));
    await _show(t, preview, still: true);
    await t.pump();
    expect(t.binding.transientCallbackCount, 0);
  });

  testWidgets('available border and effect artwork replace stand-ins and respect motion preference', (t) async {
    final ring = CosmeticCatalog.find(CosmeticKind.border, 'neon-tube')!;
    _assets(t, (key) async => _fixture());
    art.reset({ring.asset, embers.asset, embers.animated});
    const preview = SizedBox(
      width: 200,
      height: 240,
      child: Stack(
        children: [
          Center(
            child: DressedFace(
              face: SizedBox.square(dimension: 88),
              size: 88,
              cosmetics: Cosmetics(border: 'neon-tube'),
            ),
          ),
          Positioned.fill(child: ProfileEffectLayer(id: 'embers')),
        ],
      ),
    );
    String asset(String key) => (t.widget<Image>(_key(key)).image as AssetImage).assetName;
    await _show(t, preview);
    expect(asset('border-neon-tube'), ring.asset);
    expect(t.getSize(_key('border-neon-tube')), const Size.square(102.4));
    expect(asset('effect-embers'), embers.animated);
    await _show(t, preview, still: true);
    expect(asset('effect-embers'), embers.asset);
    await t.pumpWidget(const SizedBox());
  });

  test('a frame leaves room for its fittings on each side of the card', () {
    const width = CardFrame.cardR - CardFrame.cardL;
    final reach = CardFrame.reachOf('space-station', width);
    expect(reach, const EdgeInsets.fromLTRB(70.5, 38, 166.5, 53));
    expect(CardFrame.reach(width * 2), reach * 2);
  });

  testWidgets('swapping shaders can disable and resume animation without leaking a shared ticker', (t) async {
    final h = await SpaceHarness.load(t);
    final clock = IonClock.instance;
    final prior = clock.users;
    final choice = ValueNotifier(('fire-crown', false));
    addTearDown(choice.dispose);
    await pumpScreen(
      t,
      h.sheet,
      ValueListenableBuilder(
        valueListenable: choice,
        builder: (context, value, _) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: value.$2),
          child: Center(
            child: ShaderCosmetic(kind: CosmeticKind.decoration, id: value.$1, face: 90),
          ),
        ),
      ),
      AppState(),
    );
    expect(clock.users, prior + 1);
    final side = 90 + 2 * ShaderCosmetic.reachOf(90);
    expect(t.getSize(find.byType(ShaderCosmetic)), Size.square(side));
    choice.value = ('missing-piece', true);
    await t.pump();
    expect(clock.users, prior);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await t.pump();
    expect(t.takeException(), isNull);
    expect(t.getSize(find.byType(ShaderCosmetic)), Size.square(side));
    choice.value = ('missing-piece', false);
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(clock.users, prior, reason: 'A missing shader cannot animate and must not keep the 30 fps clock awake');
    choice.value = ('fire-crown', false);
    await t.pump();
    expect(clock.users, prior + 1);
    await t.pumpWidget(const SizedBox());
    expect(clock.users, prior);
  });

  testWidgets('a frame distributed only as WebP shows its first frame', (t) async {
    art.reset({frame.animated});
    final requests = <String>[];
    _assets(t, (key) async {
      requests.add(key);
      if (key != frame.animated) return null;
      return ByteData.sublistView(File('assets/cosmetics/frames/crystal-valley.webp').readAsBytesSync());
    });
    await _show(t, card(frame.id));
    expect(requests, [frame.animated]);
    await _until(t, () => _key('frame-new-frame').evaluate().isNotEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a profile with no active effect schedules no idle frames', (t) async {
    await _show(t, const ProfileEffectLayer(id: ''));
    await t.pump();
    expect(t.binding.transientCallbackCount, 0);
    await _show(t, const ProfileEffectLayer(id: 'embers'));
    await t.pump();
    expect(t.binding.transientCallbackCount, greaterThan(0));
    await _show(t, const ProfileEffectLayer(id: ''));
    await t.pump();
    expect(t.binding.transientCallbackCount, 0);
  });

  testWidgets('a missing asset shows a painted ring and never overlays the content with a missing frame', (t) async {
    Widget ring(String id) => DressedFace(
      size: 80,
      face: const SizedBox.square(dimension: 80),
      cosmetics: Cosmetics(border: id),
    );
    await _show(t, ring('neon-tube'));
    final first = t.widget<CustomPaint>(_key('border-neon-tube'));
    expect(first.size, const Size.square(80));
    await _show(t, ring('silver-filigree'));
    final second = t.widget<CustomPaint>(_key('border-silver-filigree'));
    expect(second.painter!.shouldRepaint(first.painter!), isTrue);
    await _show(t, card(frame.id));
    expect(_key('frame-new-frame'), findsNothing);
    expect(t.getSize(find.byType(CardFrame)), const Size(230, 310));
  });

  testWidgets('a short card can compress the image rails without changing its child bounds', (t) async {
    final station = CosmeticCatalog.find(CosmeticKind.frame, 'space-station')!;
    art.reset({station.asset});
    await _show(t, CardFrame(id: station.id, child: const SizedBox(width: 280, height: 75)));
    await _until(t, () => _key('frame-space-station').evaluate().isNotEmpty);
    expect(t.getSize(_key('frame-space-station')), const Size(280, 75));
    expect(t.takeException(), isNull);
  });
}
