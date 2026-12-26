// Faces (lib/ui/common/avatar.dart), and the bevelled buttons, wells and title bars of the Dial-Up look
// (lib/ui/dialup/dialup.dart).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart' show AppIcon, Lucide;
import 'package:ghost_messaging/art/pixel_emoji.dart' show PixelEmoji;
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/packs/resource_pack.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/friend_directory.dart';
import 'package:ghost_messaging/ui/common/avatar.dart';
import 'package:ghost_messaging/ui/common/skeleton.dart';
import 'package:ghost_messaging/ui/dialup/dialup.dart';
import 'package:glacier/glacier.dart';

import '../../support/list_harness.dart';

class _Photos implements SmsCalls {
  final requests = <String, Completer<Uint8List?>>{};
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic args]) async {
    if (method != 'photo') return null;
    final key = args['uri'] as String;
    final answer = requests.putIfAbsent(key, Completer<Uint8List?>.new);
    return (await answer.future) as T?;
  }
}

ui.Image _sprite(Color color) {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(color, BlendMode.src);
  final picture = recorder.endRecording();
  final image = picture.toImageSync(44, 44);
  picture.dispose();
  return image;
}

ResourcePack _localPack() {
  const ink = Color(0xFF445566);
  final current = ResourcePacks.instance.current;
  final pack = ResourcePack(
    entry: const PackEntry(id: 'local', name: 'Offline textures', author: 'Fixture', commit: 'local'),
    sprites: {
      'chatbox/buttons_background_stones': _sprite(const Color(0xFF333333)),
      'other/window_close_button': _sprite(const Color(0xFF006600)),
      'other/window_close_button_hovered': _sprite(const Color(0xFFFFFFFF)),
      'other/minimap_orb_frame_small': _sprite(const Color(0xFF335500)),
      'chatbox/button': _sprite(const Color(0xFFDDBBAA)),
      'chatbox/button_hovered': _sprite(const Color(0xFFABABAB)),
      'chatbox/button_selected': _sprite(const Color(0xFFBBAADD)),
      'chatbox/background': _sprite(const Color(0xFFFFBB11)),
      'chatbox/ground': _sprite(const Color(0xFF885544)),
      'button/frame': _sprite(const Color(0xFF112233)),
      'resizeable_mode/side_panel_background': _sprite(const Color(0xFF6699CC)),
    },
    colours: const PackColours(window: ink, panel: ink, parchment: ink, band: ink, button: ink, line: ink),
  );
  ResourcePacks.instance.current = pack;
  addTearDown(() {
    ResourcePacks.instance.current = current;
    for (final image in pack.sprites.values) {
      image.dispose();
    }
  });
  return pack;
}

Future<void> _show(WidgetTester t, Widget body, {bool bevel = false, bool paper = false, String platform = 'desktop'}) async {
  final base = await loadSheet(t);
  final extra = TokenSheet.parse(
    ':root { --app-chrome-style: bevel; --app-chrome-sprites: pack; --app-emoji: pixel; '
    '--app-titlebar: #112233; --app-titlebar-end: #006699; --app-well: ${paper ? "parchment" : "panel"}; }',
  );
  final sheet = bevel ? TokenSheet.kept([...base.rules, ...extra.rules]) : base;
  await pumpScreen(t, sheet, Center(child: body), AppState(), platform: platform);
}

Widget _contact(String photo, {String address = '123', String name = 'Ada Reed'}) => Avatar(
  people: [Person(address: address, name: name, photo: photo)],
  presence: false,
  size: 42,
);

void main() {
  final bytes = File('test/fixtures/circle-face.png').readAsBytesSync();

  testWidgets('a reused avatar ignores a late contact photo and keeps the second contact’s initials', (t) async {
    final gateway = _Photos(), prior = Sms.calls;
    Sms.calls = gateway;
    addTearDown(() => Sms.calls = prior);
    final uri = ValueNotifier('content://test/first');
    addTearDown(uri.dispose);
    await _show(
      t,
      ValueListenableBuilder(
        valueListenable: uri,
        builder: (_, id, _) => id.endsWith('first') ? _contact(id) : _contact(id, address: '456', name: 'Ben Lee'),
      ),
    );
    expect(find.byType(SkeletonPicture), findsOneWidget);
    uri.value = 'content://test/next';
    await t.pump();
    gateway.requests['content://test/first']!.complete(bytes);
    await t.pump();
    expect(find.byType(SkeletonPicture), findsOneWidget);
    gateway.requests[uri.value]!.complete(null);
    await settle(t);
    expect(find.text('BL'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('photo bytes replace the loading avatar without changing its dimensions', (t) async {
    final gateway = _Photos(), prior = Sms.calls;
    Sms.calls = gateway;
    addTearDown(() => Sms.calls = prior);
    const uri = 'content://test/ada';
    await _show(t, _contact(uri));
    final size = t.getSize(find.byType(Avatar));
    gateway.requests[uri]!.complete(bytes);
    await settle(t);
    final provider = t.widget<Image>(find.byType(Image)).image as ResizeImage;
    expect((provider.imageProvider as MemoryImage).bytes, bytes);
    expect(provider.width, 168);
    expect(t.getSize(find.byType(Avatar)), size);
  });

  testWidgets('a username avatar resolves the correct friend and falls back when no picture is available', (t) async {
    final friends = Buddies.instance, original = friends.all;
    friends.all = [Buddy(username: 'ada', id: '123', key: 'key', picture: base64Encode(bytes))];
    addTearDown(() => friends.all = original);
    await _show(t, _contact('${FriendDirectory.photoPrefix}123'));
    final image = t.widget<Image>(find.byType(Image)).image as ResizeImage;
    expect((image.imageProvider as MemoryImage).bytes, orderedEquals(bytes));
    await _show(t, _contact('${FriendDirectory.photoPrefix}unknown'));
    expect(find.text('AR'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('an HTTPS avatar uses the cached image with a size-limited decode', (t) async {
    const url = 'https://example.invalid/faces/123';
    final provider = ResizeImage.resizeIfNeeded(168, null, const NetworkImage(url));
    final key = await provider.obtainKey(ImageConfiguration.empty);
    final cache = PaintingBinding.instance.imageCache;
    cache.putIfAbsent(key, () => OneFrameImageStreamCompleter(Future.value(ImageInfo(image: _sprite(const Color(0xFF0099CC))))));
    addTearDown(() => cache.evict(key));
    await _show(t, _contact(url));
    expect(t.widget<Image>(find.byType(Image)).image, provider);
    expect(find.byType(ClipOval), findsOneWidget);
    expect(find.text('AR'), findsNothing);
  });

  testWidgets('a bevel group uses one square face and does not overlap contact initials', (t) async {
    await _show(
      t,
      const Avatar(
        size: 54,
        people: [
          Person(address: 'a', name: 'Ana'),
          Person(address: 'b', name: 'Bill'),
        ],
      ),
      bevel: true,
    );
    expect(t.getSize(find.byType(DialupFace)), const Size.square(54));
    expect(find.text('A'), findsNothing);
    expect(find.text('B'), findsNothing);
  });

  BevelPainter paintOf(WidgetTester t, Finder frame) {
    final paint = find.descendant(of: frame, matching: find.byWidgetPredicate((w) => w is CustomPaint && w.painter is BevelPainter));
    return t.widget<CustomPaint>(paint).painter! as BevelPainter;
  }

  testWidgets('buttons choose separate normal, hover and pressed images, with press taking precedence', (t) async {
    final pack = _localPack();
    final mode = ValueNotifier((false, false));
    addTearDown(mode.dispose);
    await _show(
      t,
      ValueListenableBuilder(
        valueListenable: mode,
        builder: (_, value, _) => Bevel(
          kind: BevelKind.button,
          style: value.$1 ? BevelStyle.pressed : BevelStyle.raised,
          hovered: value.$2,
          child: const SizedBox(width: 100, height: 48),
        ),
      ),
      bevel: true,
    );
    BevelPainter button() => paintOf(t, find.byType(Bevel));
    final normal = button();
    expect(normal.sprite?.image, same(pack['chatbox/button']));
    mode.value = (false, true);
    await t.pump();
    final hover = button();
    expect(hover.sprite?.image, same(pack['chatbox/button_hovered']));
    expect(hover.shouldRepaint(normal), isTrue);
    mode.value = (true, true);
    await t.pump();
    final pressed = button();
    expect(pressed.sprite?.image, same(pack['chatbox/button_selected']));
    expect(pressed.shouldRepaint(hover), isTrue);
  });

  for (final desktop in [false, true]) {
    testWidgets('parchment wells preserve the frame and reserve half the inset for a short field, desktop=$desktop', (t) async {
      final pack = _localPack();
      final scale = desktop ? 1.5 : 2.0;
      await _show(
        t,
        const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Bevel(style: BevelStyle.sunken, child: SizedBox(width: 152, height: 80)),
            Bevel(style: BevelStyle.sunken, small: true, child: SizedBox(width: 152, height: 28)),
            Bevel(child: SizedBox(width: 160, height: 52)),
          ],
        ),
        bevel: true,
        paper: true,
        platform: desktop ? 'desktop' : 'mobile',
      );
      final frames = find.byType(Bevel);
      for (final (index, s) in [(0, scale), (1, scale / 2)]) {
        final frame = frames.at(index);
        final paint = paintOf(t, frame);
        expect(paint.sprite?.image, same(pack['chatbox/background']));
        expect(paint.sprite?.tile, same(pack['chatbox/ground']));
        expect(paint.sprite?.scale, s);
        expect(t.getSize(frame).width, 152 + 2 * pack.parchmentEdge * s);
      }
      expect(paintOf(t, frames.last).sprite?.image, same(pack['button/frame']));
      expect(t.getSize(frames.last).width, 160 + 4 * scale);
    });
  }

  testWidgets('panel wells tile their texture unless the caller explicitly specifies a color', (t) async {
    final pack = _localPack();
    await _show(
      t,
      const Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Bevel(style: BevelStyle.sunken, child: SizedBox.square(dimension: 70)),
          Bevel(style: BevelStyle.sunken, color: Color(0xFF119999), child: SizedBox.square(dimension: 70)),
        ],
      ),
      bevel: true,
    );
    final frames = find.byType(Bevel);
    expect(paintOf(t, frames.first).sprite?.tile, same(pack['resizeable_mode/side_panel_background']));
    expect(paintOf(t, frames.last).sprite, isNull);
    expect(t.getSize(frames.last).width, 70 + 2 * Bevel.edgeOf(t.element(frames.last)));
  });

  testWidgets('a disabled toolbar icon dims its existing ink without an opacity layer', (t) async {
    const ink = Color(0x80112233);
    await _show(
      t,
      const DialupTool(icon: Lucide.copy, label: 'Copy invite', color: ink, onPressed: null),
      bevel: true,
    );
    final tool = find.byType(DialupTool);
    final icon = t.widget<AppIcon>(find.descendant(of: tool, matching: find.byType(AppIcon)));
    expect(icon.color, ink.withValues(alpha: ink.a * 0.4));
    expect(find.descendant(of: tool, matching: find.byType(Opacity)), findsNothing);
  });

  testWidgets('holding a toolbar tool sinks its icon and releasing performs the action once', (t) async {
    var presses = 0;
    const mark = ValueKey('invite mark');
    await _show(
      t,
      DialupTool(
        icon: Lucide.copy,
        label: 'Copy invite',
        mark: const SizedBox.square(key: mark, dimension: 18),
        onPressed: () => presses++,
      ),
      bevel: true,
    );
    final icon = find.byKey(mark);
    final original = t.getCenter(icon);
    final press = await t.startGesture(original);
    await t.pump(const Duration(milliseconds: 160));
    expect(paintOf(t, find.byType(DialupTool)).style, BevelStyle.pressed);
    expect(t.getCenter(icon), original + const Offset(1, 1));
    expect(presses, 0);
    await press.up();
    await settle(t);
    expect(presses, 1);
    expect(t.getCenter(icon), original);
  });

  testWidgets('a profile and a call use the same local orb at different sizes', (t) async {
    final pack = _localPack();
    final size = ValueNotifier(44.0);
    addTearDown(size.dispose);
    await _show(
      t,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const PackOrb(size: 68, child: Text('Profile')),
          ValueListenableBuilder(
            valueListenable: size,
            builder: (_, size, _) => VoiceFace(size: size, child: const Text('Call')),
          ),
        ],
      ),
      bevel: true,
    );
    final face = find.byType(PackOrb);
    final orb = t.widget<CustomPaint>(find.descendant(of: face, matching: find.byType(CustomPaint))).painter! as OrbPainter;
    expect(orb.shouldRepaint(OrbPainter(pack['other/minimap_orb_frame_small']!)), isFalse);
    expect(orb.shouldRepaint(OrbPainter(pack['chatbox/button']!)), isTrue);
    expect(t.getSize(face), const Size.square(68));
    expect(t.getSize(find.descendant(of: face, matching: find.byType(ClipOval))), const Size.square(52));
    SquirclePainter paint() =>
        t.widget<CustomPaint>(find.descendant(of: find.byType(VoiceFace), matching: find.byType(CustomPaint))).painter! as SquirclePainter;
    final first = paint();
    expect(first.orb, same(pack['other/minimap_orb_frame_small']));
    expect(first.scale, 1);
    size.value = 88;
    await t.pump();
    expect(paint().scale, 2);
    expect(paint().shouldRepaint(first), isTrue);
  });

  testWidgets('a title holds its background color until the close button area starts', (t) async {
    await _show(t, TitleBar(title: 'Call', onClose: () {}), bevel: true);
    final decoration =
        t.widget<DecoratedBox>(find.descendant(of: find.byType(TitleBar), matching: find.byType(DecoratedBox)).first).decoration as BoxDecoration;
    final gradient = decoration.gradient! as LinearGradient;
    expect(gradient.colors.map((color) => color.toARGB32()), [0xff112233, 0xff112233, 0xff006699]);
    final width = t.getSize(find.byType(TitleBar)).width;
    expect(gradient.stops, [0.0, (width - TitleBarButton.deskTarget - 8) / width, 1.0]);
  });

  testWidgets('replacing a resource pack repaints the title and its close button', (t) async {
    _localPack();
    var closes = 0;
    Widget title() => TitleBar(title: 'Voice', onClose: () => closes++);
    await _show(t, title(), bevel: true);
    final painters = find.descendant(of: find.byType(TitleBar), matching: find.byWidgetPredicate((w) => w is CustomPaint && w.painter != null));
    final before = t.widgetList<CustomPaint>(painters).map((w) => w.painter!).toList();
    _localPack();
    await _show(t, title(), bevel: true);
    final after = t.widgetList<CustomPaint>(painters).map((w) => w.painter!).toList();
    expect(after, hasLength(2));
    expect(after.first.shouldRepaint(before.first), isTrue);
    expect(after.last.shouldRepaint(before.last), isTrue);
    await t.tap(find.byType(TitleBarButton));
    await settle(t);
    expect(closes, 1);
  });

  testWidgets('a pixel emoji button keeps its full accessible label and action', (t) async {
    var sent = false;
    const label = 'Send ⭐';
    await _show(t, RetroButton(label: label, onPressed: () => sent = true), bevel: true);
    expect(t.widget<PixelEmoji>(find.byType(PixelEmoji)).emoji, '⭐');
    expect(t.getSemantics(find.byType(RetroButton)).label, label);
    await t.tap(find.byType(RetroButton));
    await settle(t);
    expect(sent, isTrue);
  });

  testWidgets('an accessible label replaces the visible caption in a retro button', (t) async {
    var saved = false;
    await _show(t, RetroButton(label: 'Save', semanticLabel: 'Save the current draft', onPressed: () => saved = true));
    expect(find.text('Save'), findsOneWidget);
    expect(t.getSemantics(find.byType(RetroButton)).label, 'Save the current draft');
    await t.tap(find.byType(RetroButton));
    await settle(t);
    expect(saved, isTrue);
  });
}
