// The sixth performance audit, batch "memory2": memory held for nothing, counted.
//
// Each measurement prints one line, `PERF|<finding>|<what was counted>|<number>|<unit>`. Decoded pictures are counted
// as dart:ui makes and disposes of them, not by any cache's own count. A megabyte is 1,048,576 bytes, as Flutter's
// limit has it, and is worked out from the sizes of the pictures counted. Every number is exact; none is a timing.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart' show AppAccountProfiles;
import 'package:ghost_messaging/ai/qwen.dart' show Qwen;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/desktop/main.dart' show desktopMain;
import 'package:ghost_messaging/chat/effects.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:uplink_crypto/crypto.dart' show NetKeys;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/net/net.dart' show Net;
import 'package:ghost_messaging/perf/pictures_away.dart';
import 'package:ghost_messaging/perf/memory_policy.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/circles/circle_list.dart' show CircleBanner;
import 'package:ghost_messaging/files/ui/file_badge.dart' show FileTilePicture;
import 'package:ghost_messaging/files/ui/file_preview.dart' show InspectorPicture;
import 'package:ghost_messaging/files/ui/files_screen.dart';
import 'package:ghost_messaging/files/ui/tile_picture.dart' show TilePicture;
import 'package:ghost_messaging/ui/chat/thread.dart' show threadPictureForTest;
import 'package:ghost_messaging/voice/recorder.dart' show CallRecorder;
import 'package:ghost_messaging/voice/voice.dart';
import 'package:ghost_messaging/web/app.dart' show webMain;
import 'package:ghost_messaging/web/browser.dart' show MemoryBrowser, MemoryBrowserProfile;
import 'package:glacier/glacier.dart' show TokenSheet;
import 'package:image/image.dart' as img;

import '../support/list_harness.dart';
import '../support/unreadable_store.dart';

void _perf(String finding, String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

const _megabyte = 1 << 20;

/// [n] to one decimal place.
double _tenth(num n) => (n * 10).round() / 10;

/// The decoded pictures memory is held for, counted from now on: every `ui.Image` made and not yet disposed of. One
/// picture may have several (its cache's, its widget's), and its memory goes with the last of them.
class _Decoded {
  /// Those less than [across] pixels wide are left out (an icon, an emoji).
  _Decoded({int across = 0}) {
    ui.Image.onCreate = (image) {
      if (image.width < across) return;
      made++;
      _open.add(image);
    };
    ui.Image.onDispose = _open.remove;
    addTearDown(() => ui.Image.onCreate = ui.Image.onDispose = null);
  }

  final _open = <ui.Image>{};

  /// How many handles were made in all.
  int made = 0;

  int get handles => _open.length;

  /// One handle of each picture there is memory for.
  List<ui.Image> get pictures {
    final each = <ui.Image>[];
    for (final image in _open) {
      if (!each.any(image.isCloneOf)) each.add(image);
    }
    return each;
  }

  double get megabytes => _tenth(pictures.fold<int>(0, (sum, p) => sum + p.width * p.height * 4) / _megabyte);

  /// Prints how many there are, and their megabytes.
  void perf(String finding, String when) {
    _perf(finding, 'decoded pictures held $when', pictures.length, 'pictures');
    _perf(finding, 'handles open on them $when', handles, 'handles');
    _perf(finding, 'megabytes they take $when', megabytes, 'MB');
  }
}

/// A PNG of one flat colour, made up to [bytes] long with what no reader of it looks at, as a photo's file is long.
Uint8List _png(int w, int h, {int bytes = 0}) {
  final im = img.Image(width: w, height: h, numChannels: 4);
  img.fill(im, color: img.ColorRgba8(0x33, 0x66, 0x99, 255));
  final made = img.encodePng(im, level: 1);
  return bytes <= made.length ? Uint8List.fromList(made) : (Uint8List(bytes)..setRange(0, made.length, made));
}

/// The size a chat's picture is made at here: 560 by 640, 1.4 MB decoded.
final _photo = _png(560, 640);

/// Real time for the engine to decode in, a frame at a time, until [done].
Future<void> _until(WidgetTester tester, bool Function() done, String what) async {
  for (var i = 0; i < 500 && !done(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump();
  }
  expect(done(), isTrue, reason: 'waited five seconds for $what');
}

/// How many pictures are drawn on the screen now, decoded (not the small ones an icon may be).
int _drawn(WidgetTester tester) => tester.widgetList<RawImage>(find.byType(RawImage)).where((r) => (r.image?.width ?? 0) >= 200).length;

/// The app put away or brought back, as its engine says it: each of [states] in turn.
void _go(WidgetTester tester, List<AppLifecycleState> states) => states.forEach(tester.binding.handleAppLifecycleStateChanged);

/// The phone's side of the texts: each picture asked for is [file], a list of its own each time.
void _phone(Uint8List Function(int id) file, {List<int>? asked}) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
    if (call.method != 'part') return null;
    final id = ((call.arguments as Map)['id'] as num).toInt();
    asked?.add(id);
    return file(id);
  });
}

/// A computer linked to a phone, which has the pictures of its texts.
class _LinkedComputer implements SmsCalls {
  _LinkedComputer({this.size = _megabyte});
  final int size;
  int asked = 0;

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method != 'part') return null;
    asked++;
    return Uint8List(size) as T;
  }
}

/// Begins what lets decoded pictures go while the app is put away.
void _start() {
  PicturesAway.start();
  addTearDown(PicturesAway.stop);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('decoded pictures while the app is put away', () {
    const seen = 48, onScreen = 6;
    const retained = MemoryPolicy.lowMemory ? 35 : seen; // 48 MiB fits 35 decoded 560 × 640 images.

    /// A chat's pictures looked at, [onScreen] at a time, the last of them left on the screen. They are numbered after
    /// [from], so that none is among the forty Sms still keeps from an earlier test: such a one never comes, that test's
    /// clock having stopped.
    Future<_Decoded> lookAt(WidgetTester tester, {int pictures = seen, int from = 0}) async {
      _phone((_) => _photo);
      final TokenSheet sheet = await loadSheet(tester);
      final state = AppState();
      await pumpScreen(tester, sheet, const SizedBox(), state);
      PaintingBinding.instance.imageCache.clear();
      await tester.pump(const Duration(seconds: 1));
      final decoded = _Decoded(across: 200);
      for (var at = from; at < from + pictures; at += onScreen) {
        await pumpScreen(
          tester,
          sheet,
          SingleChildScrollView(key: ValueKey(at), child: Column(children: [for (var k = 1; k <= onScreen; k++) threadPictureForTest(id: at + k, maxWidth: 300)])),
          state,
        );
        await _until(tester, () => _drawn(tester) == onScreen, 'the pictures to be decoded');
      }
      await settle(tester);
      expect(decoded.pictures, hasLength(pictures > retained ? retained : pictures));
      return decoded;
    }

    /// Brought back to the screen: what is on it is there in every frame, and nothing of it is decoded again.
    Future<int> back(WidgetTester tester, _Decoded decoded, List<AppLifecycleState> states) async {
      final before = decoded.made;
      for (final state in states) {
        tester.binding.handleAppLifecycleStateChanged(state);
        expect(_drawn(tester), onScreen);
        await tester.pump(const Duration(milliseconds: 20));
        expect(_drawn(tester), onScreen);
        expect(find.byKey(const ValueKey('picture-waiting')), findsNothing);
      }
      await settle(tester);
      expect(_drawn(tester), onScreen);
      return decoded.made - before;
    }

    testWidgets('memory21: a computer\'s window hidden for five minutes', (tester) async {
      _start();
      final decoded = await lookAt(tester);
      decoded.perf('memory21', 'with the window open ($seen seen, $onScreen of them on the screen)');
      _go(tester, [AppLifecycleState.inactive, AppLifecycleState.hidden]);
      await tester.pump(const Duration(minutes: 5));
      expect(tester.binding.framesEnabled, isFalse);
      decoded.perf('memory21', 'once a computer\'s window was hidden for five minutes');
      // Budget: the newest 16 MB of 65, those on the screen among them.
      expect((decoded.pictures.length, decoded.handles), (11, 23));
      final again = await back(tester, decoded, [AppLifecycleState.inactive, AppLifecycleState.resumed]);
      _perf('memory21', 'pictures on the screen decoded again as the window is shown', again, 'pictures');
      expect(again, 0);
    });

    // Android stops the frames before its engine says the memory is wanted; an iPhone's says it while they are on.
    for (final (device, away) in [
      ('an Android phone', [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused, null]),
      ('an iPhone', [AppLifecycleState.inactive, null, AppLifecycleState.hidden, AppLifecycleState.paused]),
    ]) {
      testWidgets('memory21: $device put away, its system asking for memory', (tester) async {
        _start();
        final decoded = await lookAt(tester);
        for (final state in away) {
          state == null ? tester.binding.handleMemoryPressure() : tester.binding.handleAppLifecycleStateChanged(state);
        }
        await tester.pump(const Duration(minutes: 4));
        expect(tester.binding.framesEnabled, isFalse);
        expect(PaintingBinding.instance.imageCache.currentSize, 0, reason: 'emptied by Flutter itself');
        decoded.perf('memory21', 'with $device\'s app put away and its memory asked for');
        // Budget: those on the screen, and no other.
        expect((decoded.pictures.length, decoded.handles), (onScreen, 18));
        final again = await back(tester, decoded, [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]);
        _perf('memory21', 'pictures on the screen decoded again as $device\'s app is opened', again, 'pictures');
        expect(again, 0);
      });
    }

    testWidgets('memory21: a short time away keeps the pictures', (tester) async {
      _start();
      final decoded = await lookAt(tester);
      final kept = PaintingBinding.instance.imageCache.currentSize;
      _go(tester, [AppLifecycleState.inactive, AppLifecycleState.hidden]);
      await tester.pump(PicturesAway.after - const Duration(seconds: 10));
      expect(await back(tester, decoded, [AppLifecycleState.inactive, AppLifecycleState.resumed]), 0);
      expect(decoded.pictures, hasLength(retained));
      expect(PaintingBinding.instance.imageCache.currentSize, kept);
      // The next time away is counted from its own beginning, and once: hidden, then paused.
      _go(tester, [AppLifecycleState.inactive, AppLifecycleState.hidden]);
      await tester.pump(PicturesAway.after - const Duration(seconds: 10));
      expect(decoded.pictures, hasLength(retained));
      _go(tester, [AppLifecycleState.paused]);
      await tester.pump(const Duration(seconds: 10));
      expect(decoded.pictures, hasLength(11));
      final limit = PaintingBinding.instance.imageCache.maximumSizeBytes;
      expect(limit, (MemoryPolicy.lowMemory ? 48 : 100) << 20, reason: 'as many are kept as ever once the app is back');
      await back(tester, decoded, [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]);
    });

    testWidgets('memory21: with little kept nothing goes, and no frame is run for it', (tester) async {
      _start();
      final decoded = await lookAt(tester, pictures: onScreen, from: 1000);
      final kept = PaintingBinding.instance.imageCache.currentSize;
      _go(tester, [AppLifecycleState.inactive, AppLifecycleState.hidden]);
      var frames = 0;
      tester.binding.addPostFrameCallback((_) => frames++);
      await tester.pump(const Duration(minutes: 10));
      expect(frames, 0);
      expect(PaintingBinding.instance.imageCache.currentSize, kept);
      expect(await back(tester, decoded, [AppLifecycleState.inactive, AppLifecycleState.resumed]), 0);
    });

    testWidgets('memory21: a system out of memory while the app is looked at takes nothing off the screen', (tester) async {
      _start();
      final decoded = await lookAt(tester);
      tester.binding.handleMemoryPressure();
      expect(decoded.pictures, hasLength(onScreen));
      expect(await back(tester, decoded, [AppLifecycleState.inactive, AppLifecycleState.resumed]), 0);
    });

    testWidgets('memory21: begun by each start of the app, once', (tester) async {
      final home = Directory.systemTemp.createTempSync('uplink-memory2-');
      final http = HttpOverrides.current, node = Net.p2pNode;
      final appFolder = AppAccountProfiles.appFolder, models = Qwen.folder, recordings = CallRecorder.folderForTest;
      CallRecorder.folderForTest = Directory('${home.path}/recordings');
      addTearDown(() {
        PicturesAway.stop();
        HttpOverrides.global = http;
        Net.p2pNode = node;
        AppAccountProfiles.appFolder = appFolder;
        Qwen.folder = models;
        CallRecorder.folderForTest = recordings;
        home.deleteSync(recursive: true);
      });
      // A browser rejected before WebAssembly opens cannot ask the core for its picture policy.
      PicturesAway.stop();
      const unfit = "This browser can't run Uplink.";
      await tester.runAsync(() => webMain(browser: MemoryBrowser(unfit: unfit)));
      await settle(tester);
      expect(find.text(unfit), findsOneWidget);
      expect(PicturesAway.started, isFalse);
      // A supported browser opens the core before checking the tab lock. Hold that lock so that,
      // as on the computer with an unreadable store, no account or network services start.
      final profile = MemoryBrowserProfile();
      await MemoryBrowser(profile: profile).holdTab(onAsked: () async {});
      // A phone's start is covered by test/ui/shell/phone_launch_test.dart.
      UnreadableStore(Directory('${home.path}/standalone'));
      for (final (what, start) in [
        ('a computer', () => desktopMain(folder: home.path, peers: const [], bonjour: false, updates: false)),
        ('a browser', () => webMain(browser: MemoryBrowser(profile: profile))),
      ]) {
        PicturesAway.stop();
        expect(PicturesAway.started, isFalse);
        await tester.runAsync(start);
        expect(PicturesAway.started, isTrue, reason: what);
        await settle(tester);
      }
      // Said again it does nothing: stopped once, nothing is left that answers.
      await tester.pumpWidget(const SizedBox());
      PicturesAway.start();
      PicturesAway.stop();
      _go(tester, [AppLifecycleState.inactive, AppLifecycleState.hidden]);
      var frames = 0;
      tester.binding.addPostFrameCallback((_) => frames++);
      tester.binding.handleMemoryPressure();
      expect(frames, 0);
      _go(tester, [AppLifecycleState.inactive, AppLifecycleState.resumed]);
      await tester.pump();
    });
  });

  group('an effect\'s pictures', () {
    Finder playing(ScreenEffect effect) => find.byWidgetPredicate((w) => w is CustomPaint && w.painter is EffectPainter && (w.painter! as EffectPainter).effect == effect);

    /// [effect] played to its end on [layer].
    Future<void> play(WidgetTester tester, GlobalKey<EffectLayerState> layer, ScreenEffect effect) async {
      layer.currentState!.play(effect);
      await _until(tester, () => playing(effect).evaluate().isNotEmpty, '${effect.name} to play');
      await tester.pump(effectDuration(effect));
      await tester.pump(const Duration(seconds: 1));
      await _until(tester, () => playing(effect).evaluate().isEmpty, '${effect.name} to end');
      await tester.pump();
    }

    Future<(TokenSheet, GlobalKey<EffectLayerState>, _Decoded)> chat(WidgetTester tester) async {
      final sheet = await loadSheet(tester);
      final layer = GlobalKey<EffectLayerState>();
      await pumpScreen(tester, sheet, EffectLayer(key: layer, style: const TextStyle(fontSize: 26)), AppState());
      return (sheet, layer, _Decoded());
    }

    testWidgets('memory22: three effects played, then the chat left', (tester) async {
      final (sheet, layer, decoded) = await chat(tester);
      for (final effect in [ScreenEffect.confetti, ScreenEffect.balloons, ScreenEffect.fireworks]) {
        await play(tester, layer, effect);
      }
      expect(decoded.made, 36, reason: 'twelve pictures an effect');
      decoded.perf('memory22', 'once three effects have played');
      _perf('memory22', 'effects whose pictures are kept once three have played', EffectSprites.held, 'effects');
      // Budget: the last one's while the chat is open, and then none.
      expect((decoded.handles, EffectSprites.held), (12, 1));
      await pumpScreen(tester, sheet, const SizedBox(), AppState());
      decoded.perf('memory22', 'once the chat is left');
      _perf('memory22', 'effects whose pictures are kept once the chat is left', EffectSprites.held, 'effects');
      expect((decoded.handles, EffectSprites.held), (0, 0));
    });

    testWidgets('memory22: played twice in a row, and turn about', (tester) async {
      final (sheet, layer, decoded) = await chat(tester);
      await play(tester, layer, ScreenEffect.hearts);
      await play(tester, layer, ScreenEffect.hearts);
      _perf('memory22', 'pictures decoded for one effect played twice in a row', decoded.made, 'pictures');
      expect(decoded.made, 12);
      await play(tester, layer, ScreenEffect.snow);
      await play(tester, layer, ScreenEffect.hearts);
      _perf('memory22', 'pictures decoded for an effect played, another, and the first again', decoded.made, 'pictures');
      expect(decoded.handles, 12);
      await pumpScreen(tester, sheet, const SizedBox(), AppState());
      expect(decoded.handles, 0);
    });

    testWidgets('memory22: the chat left while an effect\'s pictures are still being decoded', (tester) async {
      final (sheet, layer, decoded) = await chat(tester);
      layer.currentState!.play(ScreenEffect.party);
      await pumpScreen(tester, sheet, const SizedBox(), AppState());
      await _until(tester, () => decoded.made == 12, 'the pictures to be decoded');
      await settle(tester);
      decoded.perf('memory22', 'of an effect whose chat was left before it began');
      expect((decoded.handles, EffectSprites.held), (0, 0));
    });

    // A picture disposed of and still drawn would throw as it is painted, and fail these.
    testWidgets('memory22: one overtaken by another before it began', (tester) async {
      final (sheet, layer, decoded) = await chat(tester);
      layer.currentState!.play(ScreenEffect.party);
      await play(tester, layer, ScreenEffect.snow);
      await _until(tester, () => decoded.made == 24, 'both to be decoded');
      await settle(tester);
      expect((decoded.handles, EffectSprites.held), (12, 1));
      // The same again finds them decoded, and overtakes itself.
      layer.currentState!.play(ScreenEffect.snow);
      await play(tester, layer, ScreenEffect.snow);
      expect((decoded.made, decoded.handles), (24, 12));
      await pumpScreen(tester, sheet, const SizedBox(), AppState());
      expect(decoded.handles, 0);
    });

    testWidgets('memory22: two chats open at once, one of them covered, and an effect begun over another', (tester) async {
      final sheet = await loadSheet(tester);
      final state = AppState();
      final left = GlobalKey<EffectLayerState>(), right = GlobalKey<EffectLayerState>();
      Widget layer(GlobalKey<EffectLayerState> key, {bool seen = true}) =>
          Expanded(child: TickerMode(enabled: seen, child: EffectLayer(key: key, style: const TextStyle(fontSize: 26))));
      await pumpScreen(tester, sheet, Row(children: [layer(left), layer(right)]), state);
      final decoded = _Decoded();
      left.currentState!.play(ScreenEffect.confetti);
      right.currentState!.play(ScreenEffect.hearts);
      await _until(tester, () => playing(ScreenEffect.confetti).evaluate().isNotEmpty && playing(ScreenEffect.hearts).evaluate().isNotEmpty, 'both to play');
      await tester.pump(const Duration(milliseconds: 500));
      expect(decoded.handles, 24);
      // Another begins in the left one while its first is on: that one's pictures go, and the right one's stay.
      left.currentState!.play(ScreenEffect.fireworks);
      await _until(tester, () => playing(ScreenEffect.fireworks).evaluate().isNotEmpty, 'fireworks to play');
      await tester.pump(const Duration(milliseconds: 500));
      expect(playing(ScreenEffect.confetti), findsNothing);
      expect((decoded.made, decoded.handles), (36, 24));
      // The right one covered, its effect stands still half way for as long as that lasts, its pictures with it.
      await pumpScreen(tester, sheet, Row(children: [layer(left), layer(right, seen: false)]), state);
      await tester.pump(const Duration(minutes: 1));
      await tester.pump();
      expect(playing(ScreenEffect.fireworks), findsNothing);
      expect(playing(ScreenEffect.hearts), findsOneWidget);
      expect(decoded.handles, 24);
      // Left in the middle of it, they go, and the last asked for stay for the chat still open.
      await pumpScreen(tester, sheet, Row(children: [layer(left)]), state);
      expect((decoded.handles, EffectSprites.held), (12, 1));
      await pumpScreen(tester, sheet, const SizedBox(), state);
      expect((decoded.handles, EffectSprites.held), (0, 0));
    });

    testWidgets('memory22: pictures given to one that is no layer are never disposed of here', (tester) async {
      final given = (await tester.runAsync(() => EffectSprites.of(ScreenEffect.bye)))!;
      final (sheet, layer, _) = await chat(tester);
      expect(await tester.runAsync(() => EffectSprites.of(ScreenEffect.bye)), same(given));
      await play(tester, layer, ScreenEffect.bye);
      await play(tester, layer, ScreenEffect.wow);
      await pumpScreen(tester, sheet, const SizedBox(), AppState());
      expect([for (final sprite in [...given.heroes, ...given.props]) sprite.image.debugDisposed], everyElement(isFalse));
      given.dispose();
    });
  });

  group('a browser\'s pictures, read out of the tab', () {
    final space = VoiceChannel(seed: '92' * 32, name: 'Trip', kind: SpaceKind.files);
    late Directory dir;
    late FilesStore store;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('uplink-memory2-');
      store = FilesStore.forTest(base: null, signer: KeysSigner(NetKeys.generate()), data: dir, browser: true);
      PaintingBinding.instance.imageCache.clear();
    });
    tearDown(() async {
      await store.wipe();
      dir.deleteSync(recursive: true);
    });

    /// A photo of a megabyte.
    final photo = _png(560, 640, bytes: _megabyte);
    SpaceFile file(int n) => SpaceFile(
        id: (0xabc000 + n).toRadixString(16).padLeft(32, '0'), name: 'IMG_$n.png', size: photo.length, mime: 'image/png', sha: '', key: Uint8List(32), prefix: Uint8List(8),
        by: 'maya', byName: 'Maya', at: 1000 + n, width: 560, height: 640);
    String hold(SpaceFile f) {
      final url = (HeldFiles.sink()..add(photo)).finish('image/png');
      store.putHeld(f, url);
      return url;
    }

    /// The whole files the image cache holds as the keys of what it has decoded, which it does not count, of the
    /// pictures given to [see] as they were drawn.
    final keys = <(Object, Uint8List)>[];
    Future<void> see(WidgetTester tester) async {
      for (final image in tester.widgetList<Image>(find.byType(Image))) {
        if (image.image case final ResizeImage sized when sized.imageProvider is MemoryImage) {
          final bytes = (sized.imageProvider as MemoryImage).bytes;
          if (bytes.length == photo.length) keys.add((await sized.obtainKey(ImageConfiguration.empty), bytes));
        }
      }
    }

    int pinned() => (Set<Uint8List>.identity()..addAll([for (final (key, bytes) in keys) if (PaintingBinding.instance.imageCache.containsKey(key)) bytes])).length;

    testWidgets('memory23: a grid of forty pictures opened three times', (tester) async {
      const many = 40;
      final cache = PaintingBinding.instance.imageCache;
      final files = [for (var n = 0; n < many; n++) file(n)];
      store.put(space, files);
      files.forEach(hold);
      final sheet = await loadSheet(tester);
      final state = AppState()..set('files_view', 'grid');
      final before = HeldFiles.reads;
      final cached = <int>[];
      keys.clear();
      for (var visit = 1; visit <= 3; visit++) {
        await pumpScreen(tester, sheet, FilesSpaceScreen(key: ValueKey(visit), channel: space, store: store), state, size: const Size(1160, 3600));
        await _until(tester, () => _drawn(tester) == many, 'the grid to be drawn');
        await see(tester);
        await pumpScreen(tester, sheet, const SizedBox(), state);
        _perf('memory23', 'pictures in the image cache after visit $visit to a grid of $many', cache.currentSize, 'pictures');
        cached.add(cache.currentSize);
      }
      _perf('memory23', 'whole files read out of the tab over three visits to a grid of $many', HeldFiles.reads - before, 'files');
      _perf('memory23', 'whole files of a megabyte the image cache still holds after them, uncounted', pinned(), 'files');
      // Budget: each read and decoded once.
      expect(cached, [many, many, many]);
      expect((HeldFiles.reads - before, pinned()), (many, 0));
    });

    testWidgets('memory23: a picture the tab let go of, and held anew', (tester) async {
      final sheet = await loadSheet(tester);
      final state = AppState();
      final f = file(88);
      store.put(space, [f]);
      // Let go of before it was drawn: the small picture stands in its place, until the tab has it again.
      HeldFiles.release(hold(f));
      late StateSetter build;
      await pumpScreen(tester, sheet, StatefulBuilder(builder: (context, set) {
        build = set;
        return Center(child: SizedBox(width: 160, height: 140, child: TilePicture(channel: space, file: f, store: store)));
      }), state);
      await _until(tester, () => find.byType(FileTilePicture).evaluate().isNotEmpty, 'the small picture');
      expect(_drawn(tester), 0);
      expect(PaintingBinding.instance.imageCache.pendingImageCount, 0);
      final url = hold(f);
      build(() {});
      await _until(tester, () => _drawn(tester) == 1, 'the picture');
      expect(find.byType(FileTilePicture), findsNothing);
      // Let go of while it is on the screen it stays there, and it is in every frame while it is decoded anew.
      HeldFiles.release(url);
      build(() {});
      await tester.pump();
      expect(_drawn(tester), 1);
      final read = HeldFiles.reads;
      hold(f);
      var frames = 0;
      do {
        build(() {});
        await tester.pump(const Duration(milliseconds: 16));
        expect(_drawn(tester), 1);
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      } while (++frames < 1000 && PaintingBinding.instance.imageCache.pendingImageCount > 0);
      expect((HeldFiles.reads - read, PaintingBinding.instance.imageCache.currentSize), (1, 2));
      await tester.pump();
      expect(_drawn(tester), 1);
    });

    testWidgets('memory23: a picture selected twice in the columns, and a circle\'s banner come back to', (tester) async {
      final cache = PaintingBinding.instance.imageCache;
      final sheet = await loadSheet(tester);
      final state = AppState();
      final f = file(77);
      store.put(space, [f]);
      hold(f);
      final circle = Circle(
        seed: '44' * 32,
        owner: '',
        manifest: CircleManifest(owner: '', version: 1, name: 'Trip', hue: 'indigo', icon: 'sparkles', spaces: [CircleSpace(seed: '55' * 32, name: 'General', kind: SpaceKind.text)], extra: {
          'bf': {'id': 'ce' * 16, 'n': 'cover.png', 'z': photo.length, 'm': 'image/png', 'k': base64Encode(Uint8List(32)), 'p': base64Encode(Uint8List(8)), 'u': 'Trip', 'at': 1},
        }),
      );
      final previous = FilesStore.instance;
      FilesStore.instance = store;
      addTearDown(() => FilesStore.instance = previous);
      hold(SpaceFile.fromJson(circle.manifest.bannerFile, by: '')!);
      for (final (what, drawn, shown) in [
        ('a picture selected in the columns', 1, SizedBox(width: 300, height: 300, child: InspectorPicture(channel: space, file: f, store: store))),
        // Drawn twice: sharp, and blurred behind the circle's name.
        ('a circle\'s banner', 2, SizedBox(width: 360, height: 140, child: CircleBanner(circle: circle))),
      ]) {
        final before = HeldFiles.reads, cached = cache.currentSize;
        keys.clear();
        for (var visit = 1; visit <= 2; visit++) {
          await pumpScreen(tester, sheet, KeyedSubtree(key: ValueKey('$what $visit'), child: shown), state);
          await _until(tester, () => _drawn(tester) == drawn, what);
          await see(tester);
          await pumpScreen(tester, sheet, const SizedBox(), state);
        }
        _perf('memory23', 'whole files read out of the tab for $what, seen twice', HeldFiles.reads - before, 'files');
        _perf('memory23', 'pictures in the image cache for $what, seen twice', cache.currentSize - cached, 'pictures');
        _perf('memory23', 'whole files the image cache still holds for $what, seen twice', pinned(), 'files');
        expect((HeldFiles.reads - before, cache.currentSize - cached, pinned()), (1, 1, 0));
      }
    });
  });

  group('the pictures of texts', () {
    test('switching linked sources drops strong and weak references to the previous parts', () async {
      final calls = Sms.calls;
      addTearDown(() => Sms.calls = calls);
      Sms.calls = _LinkedComputer();
      final old = await Sms.instance.part(7017);
      final next = _LinkedComputer();
      Sms.calls = next;
      expect(await Sms.instance.part(7017), isNot(same(old)));
      expect(next.asked, 1);
    });

    testWidgets('OS pressure releases linked attachments without waiting for another read', (tester) async {
      final original = Sms.calls;
      addTearDown(() => Sms.calls = original);
      _start();
      final computer = _LinkedComputer(size: 4 * _megabyte);
      Sms.calls = computer;
      for (var id = 7201; id <= 7208; id++) {
        await Sms.instance.part(id);
      }
      final before = await Sms.instance.partsHeld();
      expect(before.bytes, (MemoryPolicy.lowMemory ? 16 : 32) * _megabyte);
      tester.binding.handleMemoryPressure();
      expect(MemoryPolicy.constrained.value, isTrue);
      expect(await Sms.instance.partsHeld(), (pictures: 4, bytes: 16 * _megabyte));
      expect(computer.asked, 8);
      PicturesAway.stop();
    });

    test('a linked computer bounds large attachments and reuses a visible evicted picture', () async {
      final calls = Sms.calls;
      addTearDown(() => Sms.calls = calls);
      final computer = _LinkedComputer(size: 4 * _megabyte);
      Sms.calls = computer;
      final visible = await Sms.instance.part(7001);
      for (var id = 7002; id <= 7016; id++) {
        await Sms.instance.part(id);
      }
      const count = MemoryPolicy.lowMemory ? 4 : 12;
      expect(await Sms.instance.partsHeld(), (pictures: count, bytes: count * 4 * _megabyte));
      expect(await Sms.instance.part(7001), same(visible));
      expect(computer.asked, 16);
      expect(await Sms.instance.partsHeld(), (pictures: count, bytes: count * 4 * _megabyte));
    });

    test('memory24: forty of a megabyte asked for on the phone', () async {
      final asked = <int>[];
      _phone((_) => Uint8List(_megabyte), asked: asked);
      for (var id = 5001; id <= 5040; id++) {
        await Sms.instance.part(id);
      }
      await Future<void>.delayed(Duration.zero);
      final held = await Sms.instance.partsHeld();
      _perf('memory24', 'megabytes of texts\' pictures the phone app holds after forty of a megabyte were seen', _tenth(held.bytes / _megabyte), 'MB');
      _perf('memory24', 'texts\' pictures the phone app holds after forty of a megabyte were seen', held.pictures, 'pictures');
      expect(asked, hasLength(40));
      const count = MemoryPolicy.lowMemory ? 8 : 16;
      for (var id = 5041 - count; id <= 5040; id++) {
        await Sms.instance.part(id);
      }
      expect(asked, hasLength(40), reason: 'the newest are not asked for again');
      expect(held, (pictures: count, bytes: count * _megabyte));
    });

    testWidgets('memory24: more of them on the screen than are kept are drawn on, asked for and decoded once', (tester) async {
      final asked = <int>[];
      final photo = _png(560, 640, bytes: 5 * _megabyte);
      _phone((_) => Uint8List.fromList(photo), asked: asked);
      final sheet = await loadSheet(tester);
      final state = AppState();
      final decoded = _Decoded(across: 200);
      const many = 6;
      late StateSetter build;
      Widget chat() => StatefulBuilder(builder: (context, set) {
        build = set;
        return SingleChildScrollView(child: Column(children: [for (var k = 1; k <= many; k++) threadPictureForTest(id: 5300 + k, maxWidth: 300)]));
      });
      await pumpScreen(tester, sheet, chat(), state);
      await _until(tester, () => _drawn(tester) == many, 'the pictures to be decoded');
      // Let go of, there being thirty megabytes of them, and found again where the screen has it.
      final first = tester.widget<FutureBuilder<Uint8List?>>(find.byKey(const ValueKey(5301))).future;
      expect(Sms.instance.part(5301), isNot(same(first)));
      for (var frame = 0; frame < 60; frame++) {
        // Built again as a chat is when anything in it changes, every third frame.
        if (frame % 3 == 0) build(() {});
        await tester.pump(const Duration(milliseconds: 16));
        expect(_drawn(tester), many);
        expect(find.byKey(const ValueKey('picture-waiting')), findsNothing);
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
      }
      // Left and come back to, they are found in the image cache, being the same files.
      await pumpScreen(tester, sheet, const SizedBox(), state);
      await pumpScreen(tester, sheet, chat(), state);
      expect(_drawn(tester), many);
      expect(asked, hasLength(many));
      expect(decoded.pictures, hasLength(many));
    });

    test('memory24: one larger than all of them may be, one still being read, and one being sent', () async {
      final asked = <int>[];
      final slow = Completer<Uint8List>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
        final id = ((call.arguments as Map)['id'] as num).toInt();
        asked.add(id);
        return switch (id) { 5201 => await slow.future, 5230 => Uint8List(17 * _megabyte), _ => Uint8List(_megabyte) };
      });
      final read = Sms.instance.part(5201);
      final sending = Uint8List(3 * _megabyte);
      Sms.instance.holdPart(-7, Future.value(sending));
      addTearDown(() {
        Sms.instance.dropPart(-7);
      });
      for (var id = 5202; id <= 5230; id++) {
        await Sms.instance.part(id);
      }
      expect(await Sms.instance.part(5230), hasLength(17 * _megabyte), reason: 'the last stays however large it is');
      expect(await Sms.instance.part(-7), same(sending), reason: 'the phone does not have it yet');
      expect(Sms.instance.part(5201), same(read), reason: 'still being read');
      slow.complete(Uint8List(_megabyte));
      await read;
      expect(asked, [for (var id = 5201; id <= 5230; id++) id], reason: 'each once');
      expect(await Sms.instance.partsHeld(), (pictures: 2, bytes: 4 * _megabyte));
    });

    test('memory24: forty of a megabyte asked for on a computer linked to the phone', () async {
      final calls = Sms.calls;
      addTearDown(() => Sms.calls = calls);
      final computer = _LinkedComputer();
      Sms.calls = computer;
      expect(Sms.remote, isTrue);
      for (var round = 0; round < 2; round++) {
        for (var id = 6001; id <= 6040; id++) {
          await Sms.instance.part(id);
        }
      }
      final held = await Sms.instance.partsHeld();
      _perf('memory24', 'texts\' pictures a linked computer holds after forty were seen twice', held.pictures, 'pictures');
      _perf('memory24', 'times a linked computer asked its phone for forty pictures seen twice', computer.asked, 'calls');
      const count = MemoryPolicy.lowMemory ? 16 : 40;
      expect((held.pictures, held.bytes), (count, count * _megabyte));
      // A file that still has another owner can be recovered via a weak reference.
      expect(computer.asked, MemoryPolicy.lowMemory ? inInclusiveRange(40, 80) : equals(40));
    });
  });
}
