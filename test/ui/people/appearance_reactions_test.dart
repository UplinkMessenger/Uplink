// How the look of things answers a change: message effects under reduced motion, a shared wallpaper, special badges
// given and revoked, and a theme changed while a profile picture is being cropped.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/backgrounds.dart';
import 'package:ghost_messaging/chat/effects.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/ui/people/picture_crop.dart';
import 'package:ghost_messaging/ui/people/special_badges.dart';
import 'package:glacier/glacier.dart';

import '../../support/list_harness.dart';

void main() {
  testWidgets('Reduced motion leaves incoming bubbles at their final size and angle', (t) async {
    for (final effect in BubbleEffect.values) {
      await t.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Center(
            child: BubbleEntrance(
              key: ValueKey(effect),
              effect: effect,
              play: true,
              child: const SizedBox(width: 140, height: 64),
            ),
          ),
        ),
      );
      await t.pump(const Duration(seconds: 2));
      final transforms = t.widgetList<Transform>(find.byType(Transform));
      expect(transforms.length, 2);
      for (final transform in transforms) {
        expect(transform.transform.isIdentity(), isTrue, reason: effect.name);
      }
    }
  });

  testWidgets('Loud swells and settles, invisible ink has no entrance', (t) async {
    for (final effect in [BubbleEffect.loud, BubbleEffect.invisibleInk]) {
      await t.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(),
          child: Center(
            child: BubbleEntrance(
              key: ValueKey(effect),
              effect: effect,
              play: true,
              child: const SizedBox(width: 150, height: 75),
            ),
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 450));
      double scale() => t.widget<Transform>(find.byType(Transform).last).transform.getMaxScaleOnAxis();
      expect(scale(), effect == BubbleEffect.loud ? greaterThan(1.35) : closeTo(1, .0001));
      await t.pump(const Duration(milliseconds: 450));
      expect(scale(), closeTo(1, .0001));
    }
  });

  test('An echo repaints when the words or playback frame change, even with the same particle seed', () {
    const time = AlwaysStoppedAnimation(.5);
    final before = EffectPainter(ScreenEffect.echo, time, 51, text: 'One');
    expect(EffectPainter(ScreenEffect.echo, time, 51, text: 'One').shouldRepaint(before), isFalse);
    expect(EffectPainter(ScreenEffect.echo, time, 51, text: 'Two').shouldRepaint(before), isTrue);
    expect(
      EffectPainter(ScreenEffect.echo, const AlwaysStoppedAnimation(.6), 51, text: 'One').shouldRepaint(before),
      isTrue,
    );
    expect(EffectPainter(ScreenEffect.echo, time, 52, text: 'One').shouldRepaint(before), isTrue);
  });

  testWidgets('A bundled overlay replaces the procedural effect, fades and releases touch input', (t) async {
    // This build ships the sprites but no full-screen overlay. Supply an
    // actual WebP from the same set as a pack with an overlay would.
    const name = 'assets/effects/balloons.webp';
    final bytes = ByteData.sublistView(File('assets/effects/balloons-p1.webp').readAsBytesSync());
    final messenger = t.binding.defaultBinaryMessenger;
    final previous = messenger.allMessagesHandler;
    addTearDown(() => messenger.allMessagesHandler = previous);
    messenger.allMessagesHandler = (channel, handler, msg) {
      if (channel == 'flutter/assets' && msg != null) {
        final key = utf8.decode(msg.buffer.asUint8List(msg.offsetInBytes, msg.lengthInBytes));
        if (key == 'AssetManifest.bin') {
          return Future.value(
            const StandardMessageCodec().encodeMessage({
              name: [
                {'asset': name},
              ],
            }),
          );
        }
        if (key == name) return Future.value(bytes);
      }
      return previous == null ? handler?.call(msg) : previous(channel, handler, msg);
    };
    var taps = 0;
    final layer = GlobalKey<EffectLayerState>();
    await t.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Stack(
            fit: StackFit.expand,
            children: [
              GestureDetector(onTap: () => taps++, behavior: HitTestBehavior.opaque),
              EffectLayer(key: layer, style: const TextStyle()),
            ],
          ),
        ),
      ),
    );
    layer.currentState!.play(ScreenEffect.balloons);
    await t.pump();
    await t.pump();
    final image = t.widget<Image>(find.byType(Image));
    expect((image.image as AssetImage).assetName, name);
    expect(image.fit, BoxFit.cover);
    final duration = effectDuration(ScreenEffect.balloons);
    await t.pump(duration * .92);
    expect(t.widget<FadeTransition>(find.byType(FadeTransition)).opacity.value, inExclusiveRange(0.0, 1.0));
    await t.tapAt(const Offset(50, 50));
    expect(taps, 1);
    await t.pump(duration * .15);
    await t.pump();
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('A shared wallpaper preserves both gradients while bubbles still use the local accent', (t) async {
    final previous = PhonePalette.current;
    addTearDown(() => PhonePalette.current = previous);
    const palette = PhonePalette({
      'accent1_50': Color(0xffeff8ff),
      'accent1_100': Color(0xffdeeaff),
      'neutral1_900': Color(0xff081120),
      'accent1_800': Color(0xff13223a),
      'accent1_200': Color(0xffb4dfff),
      'accent1_600': Color(0xff2244ab),
    });
    PhonePalette.current = palette;
    const wall = ChatBackground.wallpaper;
    final copy = ChatBackground.parse(wall.shareable!.raw);
    expect(copy.kind, 'wash');
    expect(copy.value, startsWith('#EFF8FF,#DEEAFF,#081120,'));
    final sheet = await loadSheet(t);
    for (final dark in [false, true]) {
      final theme = dark ? 'dark' : 'light';
      await pumpScreen(
        t,
        sheet,
        const ChatBackgroundLayer(background: wall),
        AppState()..setTheme(theme),
        theme: theme,
      );
      final layer = find.byType(ChatBackgroundLayer);
      final box = t.widget<DecoratedBox>(find.descendant(of: layer, matching: find.byType(DecoratedBox)));
      final gradient = (box.decoration as BoxDecoration).gradient! as LinearGradient;
      final colors = copy.colors(dark)!;
      expect(gradient.colors.map((c) => c.toARGB32()), [colors.$1.toARGB32(), colors.$2.toARGB32()]);
      expect(bubbleOf(t.element(layer).tokens, 'wallpaper'), palette.bubble(dark));
    }
    PhonePalette.current = const PhonePalette({'accent1_50': Color(0xff123456)});
    expect(wall.shareable, isNull);
    expect(wall.colors(false), isNot(copy.colors(false)));
    final tokens = t.element(find.byType(ChatBackgroundLayer)).tokens;
    expect(bubbleOf(tokens, 'wallpaper'), bubbleOf(tokens, 'ghost'));
  });

  test('A username lookup respects the selected badge, ignores duplicate responses and drops revoked badges', () {
    final badges = SpecialBadges.instance..reset();
    var changes = 0;
    void update() => changes++;
    badges.addListener(update);
    addTearDown(() {
      badges.removeListener(update);
      badges.reset();
    });
    void answer(List<String> offered) => Me.onSpecial!([], ['Kai'], {}, {'kai': offered}, {}, {'kai': 'alpha'});
    answer(['bughunter', 'alpha']);
    expect(badges.shownOf('unknown', username: 'KAI')?.id, 'alpha');
    answer(['bughunter', 'alpha']);
    expect(changes, 1);
    answer(['bughunter']);
    expect(badges.shownOf('unknown', username: 'Kai')?.id, 'bughunter');
    answer([]);
    expect(changes, 3);
    expect(badges.shownOf('unknown', username: 'kai'), isNull);
  });

  testWidgets('Changing theme while positioning a profile picture keeps the crop and updates the mask', (t) async {
    final image = MemoryImage(File('test/fixtures/circle-face.png').readAsBytesSync());
    final sheet = await loadSheet(t);
    final app = AppState()..setTheme('light');
    final page = PictureCrop(image: image, size: const Size(256, 256));
    expect(page.usagePage, 'picture/crop');
    await pumpScreen(t, sheet, page, app);
    final window = find.descendant(
      of: find.byType(PictureCrop),
      matching: find.byWidgetPredicate((w) => w is CustomPaint && w.painter != null && w.child == null),
    );
    final old = t.widget<CustomPaint>(window.first).painter!;
    await t.tap(find.byKey(const ValueKey('picture-crop-larger')));
    await settle(t);
    final viewer = find.byType(InteractiveViewer);
    double zoom() => t.widget<InteractiveViewer>(viewer).transformationController!.value.getMaxScaleOnAxis();
    expect(zoom(), greaterThan(1));
    final before = zoom();
    app.setTheme('dark');
    await pumpScreen(t, sheet, page, app, theme: 'dark');
    final updated = t.widget<CustomPaint>(window.first).painter!;
    expect(updated.shouldRepaint(old), isTrue);
    expect(zoom(), before);
  });
}
