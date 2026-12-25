// Films the app's own screens for a motion review: the real shell, sample people, one scripted moment, frame by
// frame. Each film is written as raw frames and turned into a GIF and an MP4 by tool/motion/film.mjs.
//
//   node tool/motion/film.mjs              every film
//   node tool/motion/film.mjs mark-travel  one of them
//   node tool/motion/film.mjs --cost       no pictures: what each frame of each film had to do
//
// Nothing here is imported by the app, and an ordinary test run skips it.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/appearance/looks.dart' show ghostAttrs;
import 'package:ghost_messaging/main.dart' show InkOverrides, ghostTypography;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/sms.dart' show Sms;
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:glacier/glacier.dart';

import '../studio/fixtures.dart';
import '../support/list_harness.dart';

const _root = '.';

/// Where tool/motion/film.mjs asks for its frames. Unset, the films are skipped.
final filmOut = Platform.environment['MOTION_FILM'];
final _only = Platform.environment['MOTION_ONLY'];

/// Set, a film takes no pictures and counts instead: what was built, laid out and painted for each of its frames.
final _cost = Platform.environment['MOTION_COST'] != null;

/// Fonts, faces and the sample account, once for a file of films.
Future<StudioData> filmSet() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final (family, path) in [
    ('Inter Variable', 'fonts/InterVariable-latin.ttf'),
    ('Arimo', 'fonts/ArimoVariable.ttf'),
    ('JetBrains Mono Variable', 'fonts/JetBrainsMonoVariable-latin.ttf'),
    ('Ghost Emoji Noto', 'emoji/NotoColor.ttf'),
  ]) {
    await (FontLoader(family)..addFont(rootBundle.load('assets/$path'))).load();
  }
  final data = StudioData();
  final held = Directory.systemTemp.createTempSync('uplink-film');
  FilesStore.instance = FilesStore.forTest(base: null, signer: KeysSigner(data.keys), data: held);
  String encode(String name) => base64Encode(File(name).readAsBytesSync());
  await data.start(
    images: {
      for (var i = 0; i < names.length; i++) '$i': encode('$_root/tool/design-studio/faces/$i.jpg'),
      'cover': encode('$_root/.github/readme/orbit-voice.webp'),
    },
  );
  addInboxSettings();
  // The app keeps each face's read for good. One begun under a film's clock never lands in the next film's.
  for (var i = 0; i < names.length; i++) {
    if (photo(i) case final String uri) await Sms.instance.photo(uri);
  }
  return data;
}

/// One moment of the app on film.
class Film {
  Film(this.tester, this.state);
  final WidgetTester tester;
  final AppState state;
  final frame = GlobalKey();
  final shell = GlobalKey<AppShellState>();
  final _pointer = ValueNotifier<Offset?>(null);
  final _pressed = ValueNotifier(false);
  TestGesture? _mouse;

  static const step = Duration(milliseconds: 20);

  AppShellState get app => shell.currentState!;

  /// Puts the shell (or [screen]) on a stage of [size], drawn as the app draws itself.
  Future<void> open({Size size = const Size(1180, 760), String platform = 'desktop', Widget? screen, double ratio = 2, Widget Function(Widget)? over}) async {
    ratio = double.tryParse(Platform.environment['MOTION_RATIO'] ?? '') ?? ratio;
    tester.view.devicePixelRatio = ratio;
    tester.view.physicalSize = size * ratio;
    final sheet = await loadSheet(tester);
    await tester.pumpWidget(
      RepaintBoundary(
        key: frame,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ListenableBuilder(
                listenable: state,
                builder: (context, _) => AppScope(
                  state: state,
                  child: WidgetsApp(
                    color: const Color(0xff151515),
                    debugShowCheckedModeBanner: false,
                    pageRouteBuilder: <T>(RouteSettings s, WidgetBuilder b) =>
                        PageRouteBuilder<T>(settings: s, pageBuilder: (c, _, _) => b(c)),
                    builder: (_, child) => GlacierTheme(
                      sheet: sheet,
                      attrs: ghostAttrs(state, platform),
                      typography: ghostTypography('noto'),
                      child: InkOverrides(child: (over ?? (w) => w)(GlacierToastProvider(child: child!))),
                    ),
                    home: screen ?? AppShell(key: shell),
                  ),
                ),
              ),
              if (platform == 'desktop')
                IgnorePointer(
                  child: ListenableBuilder(
                    listenable: Listenable.merge([_pointer, _pressed]),
                    builder: (_, _) => CustomPaint(painter: _Arrow(_pointer.value, _pressed.value)),
                  ),
                )
              else
                IgnorePointer(
                  child: ListenableBuilder(
                    listenable: Listenable.merge([_pointer, _pressed]),
                    builder: (_, _) => CustomPaint(painter: _Finger(_pointer.value, _pressed.value)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    await rest();
  }

  /// Lets the screen, its pictures and its reads come to rest off camera.
  Future<void> rest([int times = 3]) async {
    for (var i = 0; i < times; i++) {
      await settle(tester);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    }
    // On a busy computer a face can take a while to decode, and a film of grey rounds is no use.
    for (var i = 0, still = 0; i < 50 && still < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      await tester.pump(const Duration(milliseconds: 50));
      still = PaintingBinding.instance.imageCache.pendingImageCount == 0 ? still + 1 : 0;
    }
    await tester.pump(const Duration(milliseconds: 400));
  }

  // The camera.

  RandomAccessFile? _reel;
  Rect _view = Rect.zero;
  int _count = 0;

  /// Films [view] (points of the stage) while [act] runs, and hands the frames to tool/motion/film.mjs.
  Future<void> shoot(String name, Rect view, Future<void> Function() act, {String title = ''}) async {
    final out = Directory('$filmOut')..createSync(recursive: true);
    // On whole points: a fraction makes a picture a line taller than it says.
    _view = view = Rect.fromLTRB(view.left.roundToDouble(), view.top.roundToDouble(), view.right.roundToDouble(), view.bottom.roundToDouble());
    _count = 0;
    if (_cost) return _weigh(name, out, act);
    // Written synchronously: a sink opened under the test's own clock never flushes.
    _reel = File('${out.path}/$name.rgba').openSync(mode: FileMode.write);
    try {
      await act();
    } finally {
      _reel!.closeSync();
      _reel = null;
    }
    final ratio = tester.view.devicePixelRatio;
    File('${out.path}/$name.json').writeAsStringSync(
      jsonEncode({
        'name': name,
        'title': title,
        'width': (view.width * ratio).round(),
        'height': (view.height * ratio).round(),
        'frames': _count,
        'ms': step.inMilliseconds,
      }),
    );
  }

  final _bill = <List<int>>[];
  int _built = 0, _laid = 0, _painted = 0;

  Future<void> _weigh(String name, Directory out, Future<void> Function() act) async {
    final print = debugPrint, paint = debugOnProfilePaint, build = debugOnRebuildDirtyWidget;
    _bill.clear();
    _built = _laid = _painted = 0;
    debugOnRebuildDirtyWidget = (_, _) => _built++;
    debugOnProfilePaint = (_) => _painted++;
    debugPrintLayouts = true;
    debugPrint = (String? s, {int? wrapWidth}) => s != null && s.startsWith('Laying out') ? _laid++ : print(s, wrapWidth: wrapWidth);
    _weighing = true;
    try {
      await act();
    } finally {
      _weighing = false;
      debugPrintLayouts = false;
      debugPrint = print;
      debugOnProfilePaint = paint;
      debugOnRebuildDirtyWidget = build;
    }
    File('${out.path}/$name.cost').writeAsStringSync(jsonEncode({'name': name, 'ms': step.inMilliseconds, 'frames': _bill}));
  }

  bool _weighing = false;

  Future<void> _snap() async {
    if (_weighing) {
      _bill.add([_built, _laid, _painted]);
      _built = _laid = _painted = 0;
    }
    if (_reel == null) return;
    final surface = frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final layer = surface.debugLayer! as OffsetLayer;
      final image = await layer.toImage(_view, pixelRatio: tester.view.devicePixelRatio);
      final bytes = (await image.toByteData())!;
      image.dispose();
      _reel!.writeFromSync(bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
    });
    _count++;
  }

  /// Rolls for [ms].
  Future<void> roll(int ms) async {
    for (var t = 0; t < ms; t += step.inMilliseconds) {
      await tester.pump(step);
      await _snap();
    }
  }

  /// Lets what is asked of the machine itself (a signature, a file) come back, with no frame of it.
  Future<void> real([int ms = 40]) => tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));

  // The hand.

  /// Moves the pointer to [to] over [ms], as a hand does: quick away, slow in.
  Future<void> moveTo(Offset to, {int ms = 420}) async {
    final from = _pointer.value ?? to + const Offset(60, 90);
    if (_mouse == null) {
      _mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await _mouse!.addPointer(location: from);
    }
    final mouse = _mouse!;
    final steps = ms ~/ step.inMilliseconds;
    for (var i = 1; i <= steps; i++) {
      final at = Offset.lerp(from, to, Curves.easeInOutCubic.transform(i / steps))!;
      _pointer.value = at;
      await mouse.moveTo(at);
      await tester.pump(step);
      await _snap();
    }
  }

  Future<void> press() async {
    _pressed.value = true;
    await _mouse!.down(_pointer.value!);
    await roll(80);
    await _mouse!.up();
    _pressed.value = false;
  }

  /// Holds the button down for [ms].
  Future<void> hold(int ms) async {
    _pressed.value = true;
    await _mouse!.down(_pointer.value!);
    await roll(ms);
    await _mouse!.up();
    _pressed.value = false;
  }

  /// Takes [what] and lets it go at [to].
  Future<void> drag(Finder what, Offset to, {int ms = 700}) async {
    await moveTo(tester.getCenter(what.first), ms: 340);
    _pressed.value = true;
    await _mouse!.down(_pointer.value!);
    await roll(60);
    await moveTo(to, ms: ms);
    await roll(160);
    await _mouse!.up();
    _pressed.value = false;
  }

  Future<void> click(Finder what, {int ms = 420}) async {
    await moveTo(tester.getCenter(what.first), ms: ms);
    await press();
  }

  /// Turns the wheel by [by] over [ms], a notch at a time, where the pointer is.
  Future<void> wheel(double by, {int ms = 500}) async {
    final steps = ms ~/ step.inMilliseconds;
    var gone = 0.0;
    for (var i = 1; i <= steps; i++) {
      final to = by * Curves.easeInOutCubic.transform(i / steps);
      await tester.sendEventToBinding(PointerScrollEvent(position: _pointer.value!, scrollDelta: Offset(0, to - gone)));
      gone = to;
      await tester.pump(step);
      await _snap();
    }
  }

  /// The mouse's other button: a menu.
  Future<void> menu(Finder what, {int ms = 420, Offset by = Offset.zero}) async {
    await moveTo(tester.getCenter(what.first) + by, ms: ms);
    _pressed.value = true;
    final hand = await tester.startGesture(_pointer.value!, kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    await roll(60);
    await hand.up();
    _pressed.value = false;
  }

  /// Puts the pointer somewhere before the camera rolls.
  void place(Offset at) => _pointer.value = at;

  /// Takes the pointer off the stage without a frame of it leaving.
  void hideHand() => _pointer.value = null;

  Future<void> close() async {
    await _mouse?.removePointer();
    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester);
    tester.view.reset();
  }
}

/// A film: skipped in an ordinary run, or when another one was asked for by name.
void film(String name, String title, Future<void> Function(Film f) body, StudioData Function() data) {
  testWidgets(
    '$name · $title',
    (tester) async {
      final shadows = debugDisableShadows;
      debugDisableShadows = false;
      final f = Film(tester, data().state);
      try {
        await body(f);
        await f.close();
      } finally {
        debugDisableShadows = shadows;
      }
    },
    skip: filmOut == null || (_only != null && _only!.isNotEmpty && !_only!.split(',').contains(name)),
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

class _Arrow extends CustomPainter {
  _Arrow(this.at, this.down);
  final Offset? at;
  final bool down;

  @override
  void paint(Canvas canvas, Size size) {
    final p = at;
    if (p == null) return;
    canvas.save();
    canvas.translate(p.dx, p.dy);
    if (down) canvas.scale(.9);
    final arrow = Path()
      ..moveTo(0, 0)
      ..lineTo(0, 16.5)
      ..lineTo(4.2, 12.8)
      ..lineTo(7, 19)
      ..lineTo(9.6, 17.9)
      ..lineTo(6.9, 11.9)
      ..lineTo(12.2, 11.6)
      ..close();
    canvas.drawPath(arrow.shift(const Offset(.6, 1.2)), Paint()..color = const Color(0x66000000)..maskFilter = const ui.MaskFilter.blur(BlurStyle.normal, 1.6));
    canvas.drawPath(arrow, Paint()..color = const Color(0xff101010));
    canvas.drawPath(arrow, Paint()..color = const Color(0xffffffff)..style = PaintingStyle.stroke..strokeWidth = 1.3..strokeJoin = StrokeJoin.round);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Arrow old) => old.at != at || old.down != down;
}

class _Finger extends CustomPainter {
  _Finger(this.at, this.down);
  final Offset? at;
  final bool down;

  @override
  void paint(Canvas canvas, Size size) {
    if (at == null) return;
    canvas.drawCircle(at!, down ? 15 : 18, Paint()..color = Color(down ? 0x55ffffff : 0x26ffffff));
    canvas.drawCircle(at!, down ? 15 : 18, Paint()..color = const Color(0x59ffffff)..style = PaintingStyle.stroke..strokeWidth = 1);
  }

  @override
  bool shouldRepaint(_Finger old) => old.at != at || old.down != down;
}
