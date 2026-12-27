// The coloured light taken from someone's picture and laid round them in calls (lib/ui/people/person_light.dart), with the
// engraved lines behind a payment and the row of faces standing in a room. Checks what is painted, and that nothing
// moves under reduced motion.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:uplink_crypto/crypto.dart' show NetCrypto, NetKeys;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/sms.dart' show Person;
import 'package:ghost_messaging/standalone/friend_directory.dart';
import 'package:ghost_messaging/ui/wallet/engraved.dart';
import 'package:ghost_messaging/ui/people/person_light.dart';
import 'package:ghost_messaging/ui/look/picture_light.dart';
import 'package:ghost_messaging/ui/people/standing.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../../support/list_harness.dart';
import '../../support/solid_png.dart';
import '../../support/space_call_harness.dart' show OfflineVoiceRoute;
import '../../support/space_store.dart';

class _RecordedCanvas implements Canvas {
  final paths = <Rect>[];
  final images = <Rect>[];

  @override
  void drawPath(Path path, Paint paint) => paths.add(path.getBounds());

  @override
  void drawImageRect(ui.Image image, Rect src, Rect dst, Paint paint) => images.add(dst);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PersonLight', () {
    testWidgets('a cached portrait lights the first frame and a missing contact stays plain', (tester) async {
      final bytes = solidPng(0xff7700);
      final learned = await tester.runAsync(() => PersonLight.learn(bytes));
      expect(learned?.halo, isNotNull);
      final lights = <PersonLight>[];
      Widget capture(BuildContext context, PersonLight light) {
        lights.add(light);
        return const SizedBox.shrink();
      }

      await tester.pumpWidget(Column(children: [
        LitBy(picture: null, bytes: bytes, builder: capture),
        LitByPerson(person: const Person(address: '@missing', photo: '${FriendDirectory.photoPrefix}missing'), builder: capture),
      ]));
      expect(lights, [learned, PersonLight.plain]);
    });

    testWidgets('darkens vivid colour on light ground and falls back to plain on invalid bytes', (tester) async {
      await tester.runAsync(() async {
        final red = solidPng(0xe03030);
        final light = await PersonLight.learn(red);
        expect(identical(light, PersonLight.plain), isFalse);
        expect(light.wash, isNotNull);
        expect(light.halo, isNotNull);
        expect(light.room, isNotNull);

        const darkGround = Color(0xff101218);
        const lightGround = Color(0xfffafafa);
        const ink = Color(0xff222222);

        expect(light.on(darkGround), light.vivid);
        final onLight = light.on(lightGround);
        expect(HSLColor.fromColor(onLight).lightness, lessThanOrEqualTo(0.4001));
        expect(onLight, isNot(light.vivid));
        expect(light.heard(lightGround, ink), onLight);
        expect(PersonLight.plain.heard(lightGround, ink), ink);

        final bad = await PersonLight.learn(Uint8List.fromList([1, 2, 3, 4]));
        expect(identical(bad, PersonLight.plain), isTrue);
      });
    });

    testWidgets('LitByPerson loads from local file path and from SMS photo channel', (tester) async {
      final png = solidPng(0x22a044);
      final dir = Directory.systemTemp.createTempSync('person-light-test-');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      final file = File('${dir.path}/friend.png')..writeAsBytesSync(png);

      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
        if (call.method == 'photo') return png;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), null));

      final sheet = await loadSheet(tester);
      PersonLight? fromFile;
      PersonLight? fromSms;
      await pumpScreen(
        tester,
        sheet,
        Column(children: [
          LitByPerson(
            person: Person(address: '+15550001111', name: 'File Friend', photo: file.path),
            builder: (_, light) {
              fromFile = light;
              return const SizedBox(width: 24, height: 24);
            },
          ),
          LitByPerson(
            person: const Person(address: '+15550002222', name: 'Sms Friend', photo: 'content://photo/99'),
            builder: (_, light) {
              fromSms = light;
              return const SizedBox(width: 24, height: 24);
            },
          ),
        ]),
        AppState(),
      );

      for (var i = 0; i < 30 && (fromFile?.wash == null || fromSms?.wash == null); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(fromFile, isNotNull);
      expect(fromFile!.wash, isNotNull);
      expect(fromSms, isNotNull);
      expect(fromSms!.wash, isNotNull);
    });

    testWidgets('VoiceLight paints halo, wash, and room images from a learned PersonLight', (tester) async {
      final light = (await tester.runAsync(() => PersonLight.learn(solidPng(0x3060f0))))!;
      expect(light.wash, isNotNull);
      expect(light.halo, isNotNull);
      expect(light.room, isNotNull);

      final sheet = await loadSheet(tester);
      await pumpScreen(
        tester,
        sheet,
        MediaQuery(
          data: const MediaQueryData(size: Size(412, 892), disableAnimations: true),
          child: Column(children: [
            SizedBox(
              key: const ValueKey('voice-tile'),
              width: 120,
              height: 120,
              child: VoiceLight(light: light, level: 0.85, corner: 16, child: const SizedBox.expand()),
            ),
            SizedBox(
              key: const ValueKey('voice-face'),
              width: 80,
              height: 80,
              child: VoiceLight(light: light, level: 0.85, child: const SizedBox.expand()),
            ),
          ]),
        ),
        AppState(),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);

      final tilePainter = tester.widget<CustomPaint>(find.descendant(of: find.byKey(const ValueKey('voice-tile')), matching: find.byType(CustomPaint))).painter!;
      final tileCanvas = _RecordedCanvas();
      tilePainter.paint(tileCanvas, const Size(120, 120));
      expect(tileCanvas.images, hasLength(2), reason: 'draws both halo and wash images');

      final facePainter = tester.widget<CustomPaint>(find.descendant(of: find.byKey(const ValueKey('voice-face')), matching: find.byType(CustomPaint))).painter!;
      final faceCanvas = _RecordedCanvas();
      facePainter.paint(faceCanvas, const Size(80, 80));
      expect(faceCanvas.images, hasLength(1), reason: 'draws room image around face');
    });

    testWidgets('the call light stops pulsing when ringing ends', (tester) async {
      final ringing = ValueNotifier(true);
      addTearDown(ringing.dispose);
      await pumpScreen(
        tester,
        await loadSheet(tester),
        ValueListenableBuilder<bool>(
          valueListenable: ringing,
          builder: (_, active, _) => RungLight(picture: null, ringing: active, child: const SizedBox.expand()),
        ),
        AppState(),
      );
      expect(tester.hasRunningAnimations, isTrue);
      ringing.value = false;
      await tester.pumpAndSettle();
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('RungLight stays still under reduced motion and paints the learned room image', (tester) async {
      final png = solidPng(0xd040a0);
      final b64 = base64Encode(png);
      final sheet = await loadSheet(tester);

      await pumpScreen(
        tester,
        sheet,
        MediaQuery(
          data: const MediaQueryData(size: Size(412, 892), disableAnimations: true),
          child: SizedBox(
            key: const ValueKey('rung-box'),
            width: 320,
            height: 480,
            child: RungLight(picture: b64, ringing: true, child: const SizedBox.expand()),
          ),
        ),
        AppState(),
      );

      for (var i = 0; i < 30; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 20));
        final painter = tester.widget<CustomPaint>(find.descendant(of: find.byKey(const ValueKey('rung-box')), matching: find.byType(CustomPaint))).painter!;
        final canvas = _RecordedCanvas();
        painter.paint(canvas, const Size(320, 480));
        if (canvas.images.isNotEmpty) break;
      }

      final painter = tester.widget<CustomPaint>(find.descendant(of: find.byKey(const ValueKey('rung-box')), matching: find.byType(CustomPaint))).painter!;
      final canvas = _RecordedCanvas();
      painter.paint(canvas, const Size(320, 480));
      expect(canvas.images, hasLength(1), reason: 'paints learned room image');
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.binding.hasScheduledFrame, isFalse, reason: 'still motion does not schedule breathing frames');
    });
  });

  group('PictureLight', () {
    testWidgets('a rebuild reuses the same decoded light and painter input', (tester) async {
      final bytes = solidPng(0x224466);
      final sheet = await loadSheet(tester);
      final app = AppState();
      Future<void> show() => pumpScreen(tester, sheet, PictureLight(bytes: bytes), app);
      await show();
      final painted = find.byKey(const ValueKey('picture-light'));
      for (var i = 0; i < 50 && painted.evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      final first = tester.widget<CustomPaint>(painted).painter!;
      await show();
      final second = tester.widget<CustomPaint>(painted).painter!;
      expect(second.shouldRepaint(first), isFalse);
    });

    testWidgets('handles empty inputs and valid file path cleanly', (tester) async {
      final png = solidPng(0x2080d0, width: 64, height: 32);
      final dir = Directory.systemTemp.createTempSync('picture-light-cov-');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      final file = File('${dir.path}/sample.png')..writeAsBytesSync(png);

      await tester.runAsync(() async {
        expect(await PictureLight.make(), isNull);
        final img = await PictureLight.make(path: file.path);
        expect(img, isNotNull);
        img!.dispose();
      });
    });
  });

  group('Engraving', () {
    testWidgets('recomputes lines when payment identity changes and draws immediately under reduced motion', (tester) async {
      final sheet = await loadSheet(tester);
      final of = ValueNotifier<String>('payment-first');
      final done = ValueNotifier<bool>(true);
      final still = ValueNotifier<bool>(false);

      await pumpScreen(
        tester,
        sheet,
        ValueListenableBuilder<bool>(
          valueListenable: still,
          builder: (_, disableAnim, _) => MediaQuery(
            data: MediaQueryData(size: const Size(412, 892), disableAnimations: disableAnim),
            child: ValueListenableBuilder<String>(
              valueListenable: of,
              builder: (_, paymentId, _) => ValueListenableBuilder<bool>(
                valueListenable: done,
                builder: (_, isDone, _) => Align(
                  alignment: Alignment.topLeft,
                  child: EngravedCard(
                    of: paymentId,
                    id: 'engraved-cov',
                    done: isDone,
                    color: const Color(0xffffbd65),
                    mark: const SizedBox.square(dimension: 20),
                    who: 'You sent Maya',
                    amount: '25',
                    unit: 'stardust',
                  ),
                ),
              ),
            ),
          ),
        ),
        AppState(),
      );

      List<Rect> drawnPaths() {
        final painter = tester.widget<CustomPaint>(find.descendant(of: find.byType(Engraving), matching: find.byType(CustomPaint))).painter!;
        final canvas = _RecordedCanvas();
        painter.paint(canvas, const Size(300, 150));
        return canvas.paths;
      }

      final first = drawnPaths();
      expect(first, isNotEmpty);

      // Updating `of` in place rebuilds `_Lines` and keeps `_clock.value` in sync with `on`.
      of.value = 'payment-second';
      await tester.pump();
      final second = drawnPaths();
      expect(second, isNotEmpty);
      expect(second, isNot(first));

      // Turning off clears the engraving; turning back on under reduced motion sets `_clock.value = 1` immediately.
      still.value = true;
      done.value = false;
      await tester.pump();
      expect(drawnPaths(), isEmpty);

      done.value = true;
      await tester.pump();
      expect(drawnPaths(), equals(second));
      expect(tester.binding.hasScheduledFrame, isFalse);
    });
  });

  group('Standing', () {
    testWidgets('keeps self visible and shows overflow count pill when participants exceed most', (tester) async {
      final keys = NetKeys.generate();
      final channel = VoiceChannel.make('Lounge', owner: NetCrypto.hex(keys.public));
      final room = HangoutRoom(
        channel: channel,
        route: OfflineVoiceRoute(keys.id),
        name: 'Me',
        signer: KeysSigner(keys),
        store: MemoryHangoutStore(),
      );
      addTearDown(room.dispose);

      final ids = ['p1', 'p2', 'p3', 'p4', room.me];
      final sheet = await loadSheet(tester);
      await pumpScreen(
        tester,
        sheet,
        Center(
          child: Standing(
            room: room,
            ids: ids,
            face: 32,
            ring: const Color(0xffffffff),
            most: 4,
            lit: 0.2,
          ),
        ),
        AppState(),
      );

      expect(find.text('+2'), findsOneWidget, reason: '5 people with 3 shown leaves +2 in the overflow pill');
      expect(find.byKey(ValueKey(room.me)), findsOneWidget, reason: 'self replaces the last shown slot');
      expect(find.byKey(const ValueKey('p1')), findsOneWidget);
      expect(find.byKey(const ValueKey('p2')), findsOneWidget);
      expect(find.byKey(const ValueKey('p3')), findsNothing);
      expect(find.byKey(const ValueKey('p4')), findsNothing);
      expect(tester.getSize(find.byType(Standing)).width, standingWide(4, 32));
    });
  });
}
