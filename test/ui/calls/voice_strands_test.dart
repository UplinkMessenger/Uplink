import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/ui/spaces/space_chat_files.dart';
import 'package:ghost_messaging/ui/calls/video_engine.dart';
import 'package:ghost_messaging/ui/calls/voice.dart';
import 'package:ghost_messaging/ui/calls/voice_strands.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/heard_shapes.dart';
import 'package:ghost_messaging/voice/recording_playback.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:ghost_messaging/voice/voice_shape.dart';

import '../../support/fake_video.dart';
import '../../support/list_harness.dart';

/// Voice messages drawn as what was said (lib/voice/voice_shape.dart, lib/ui/calls/voice_strands.dart).
class _Store extends Fake with ChangeNotifier implements FilesStore {
  @override
  bool browser = false;
  final local = <String, String>{};
  int fetched = 0;
  Completer<String>? coming;
  @override
  String? cached(SpaceFile f) => local[f.id];
  @override
  Transfer? downloading(SpaceFile f) => null;
  @override
  Future<String> fetch(VoiceChannel c, SpaceFile f) {
    fetched++;
    return (coming ??= Completer<String>()).future;
  }
}

/// A second of silence and a second of a loud note, as the sound of a WAV.
File _wav(Directory dir) {
  final samples = Int16List(16000)..setAll(8000, [for (var i = 0; i < 8000; i++) (math.sin(i / 6) * 20000).round()]);
  final head = ByteData(44);
  void word(int at, String s) => [for (final (i, c) in s.codeUnits.indexed) head.setUint8(at + i, c)];
  word(0, 'RIFF');
  head.setUint32(4, 36 + samples.lengthInBytes, Endian.little);
  word(8, 'WAVEfmt ');
  head
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, 8000, Endian.little)
    ..setUint32(28, 16000, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  word(36, 'data');
  head.setUint32(40, samples.lengthInBytes, Endian.little);
  return File('${dir.path}/voice.wav')..writeAsBytesSync([...head.buffer.asUint8List(), ...samples.buffer.asUint8List()]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final channel = VoiceChannel.make('Files');
  late _Store store;
  late Directory dir;
  setUp(() {
    store = _Store();
    dir = Directory.systemTemp.createTempSync('strands');
  });
  tearDown(() {
    store.dispose();
    dir.deleteSync(recursive: true);
    VideoEngine.make = VideoEngine.defaultEngine;
    RecordingPlayback.opensHereForTest = null;
    messenger.setMockMethodCallHandler(const MethodChannel('ghost/scribe'), null);
  });

  SpaceFile file() => SpaceFile(id: NetCrypto.hex(NetCrypto.randomBytes(16)), name: 'voice.m4a', size: 30000, mime: 'audio/mp4', sha: '', key: NetCrypto.randomBytes(32), prefix: NetCrypto.randomBytes(8), by: 'a', byName: 'Maya', at: 0);
  HangoutMessage message(SpaceFile f, {String id = 'one', VoiceShape? shape}) => HangoutMessage(id: id, from: 'a', name: 'Maya', text: '', files: [f], voice: true, shape: shape, at: 0);
  Widget drawn(HangoutMessage m) => SpaceChatFiles(channel: channel, message: m, maxWidth: 420, ground: const Color(0xff222222), ink: const Color(0xffeeeeee), store: store);
  VoiceShape shapeOf(WidgetTester t, [int at = 0]) => t.widget<VoiceStrands>(find.byType(VoiceStrands).at(at)).shape;

  group('the shape', () {
    test('any number of readings becomes the same number of levels, the loudest of them full', () {
      for (final n in [1, 2, 10, 48, 49, 300, 3000]) {
        final shape = VoiceShape.of([for (var i = 0; i < n; i++) i == n ~/ 2 ? .2 : .05], const Duration(seconds: 12));
        expect(shape.levels, hasLength(VoiceShape.many), reason: '$n readings');
        expect(shape.levels.reduce(math.max), 1, reason: '$n readings');
        expect(shape.seconds, 12);
      }
      final rising = VoiceShape.of([for (var i = 1; i <= 200; i++) i / 200], const Duration(seconds: 20)).levels;
      expect(rising.first, lessThan(.15));
      expect([for (var i = 1; i < rising.length; i++) rising[i] >= rising[i - 1]], everyElement(isTrue));
    });

    test('a quiet room is not made to look like speech', () {
      expect(VoiceShape.of([for (var i = 0; i < 90; i++) .004 + .002 * (i % 3)], const Duration(seconds: 9)).levels, VoiceShape.quiet.levels);
      expect(VoiceShape.of(const [], Duration.zero).levels, VoiceShape.quiet.levels);
    });

    test('it travels as written, and nothing else is taken for one', () {
      final shape = VoiceShape.of([for (var i = 0; i < 100; i++) (i % 17) / 17], const Duration(seconds: 61));
      expect(VoiceShape.read(shape.said), shape);
      expect(shape.said, startsWith('61:'));
      for (final no in [null, 7, '', shape.said.substring(3), '${shape.said}0', shape.said.replaceFirst('61', '-1'), shape.said.toUpperCase().replaceFirst(RegExp('[0-9A-F]\$'), 'G'), '12345:${'0' * 48}', 'x' * 100000]) {
        expect(VoiceShape.read(no), isNull, reason: '$no'.substring(0, math.min(20, '$no'.length)));
      }
    });
  });

  group('on the message', () {
    test('it goes with a voice message, comes back from what is kept, and is on nothing else', () {
      final shape = VoiceShape.of([.1, .5, .2], const Duration(seconds: 3)), m = message(file(), shape: shape);
      final wire = Map<String, dynamic>.from(m.toJson());
      expect(wire['wf'], shape.said);
      expect(HangoutMessage.fromJson(wire, 'a')!.shape, shape);
      expect(HangoutMessage.fromJson(wire, 'a')!.copyWith(text: 'x').shape, shape);
      expect(HangoutMessage.fromJson({...wire, 'wf': 'nonsense'}, 'a')!.shape, isNull);
      expect(HangoutMessage.fromJson({...wire}..remove('vo'), 'a')!.shape, isNull);
      expect(message(file()).toJson().containsKey('wf'), isFalse);
    });

    testWidgets('the recorder says how loud it was before it is sent', (t) async {
      var level = .1;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
      messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => call.method == 'voiceLevel' ? level : null);
      final sheet = await loadSheet(t);
      final told = <Object>[];
      await pumpScreen(t, sheet, Column(children: [const Spacer(), VoiceRecorder(limit: 300, onDiscard: () {}, onShape: told.add, onSend: () => told.add('sent'), carrier: false)]), AppState());
      for (var i = 0; i < 20; i++) {
        if (i == 10) level = .9;
        await t.pump(const Duration(milliseconds: 100));
      }
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(told, [isA<VoiceShape>(), 'sent']);
      final shape = told.first as VoiceShape;
      expect(shape.levels.first, lessThan(.3));
      expect(shape.levels.last, 1);
      expect(shape.seconds, 2);
      await t.pumpWidget(const SizedBox());
    });
  });

  group('in one of Uplink\'s own chats', () {
    late List<FakeVideoEngine> engines;
    setUp(() {
      engines = [];
      VideoEngine.make = () => (engines..add(FakeVideoEngine(at: Duration.zero))).last;
    });

    testWidgets('it is drawn and says how long it runs before anything is fetched, and plays where it stands', (t) async {
      final sheet = await loadSheet(t);
      final f = file(), shape = VoiceShape.of([.1, .9, .3], const Duration(seconds: 65));
      await pumpScreen(t, sheet, Center(child: drawn(message(f, shape: shape))), AppState());
      expect(shapeOf(t), shape);
      expect(find.text('1:05'), findsOneWidget);
      expect((store.fetched, engines.length), (0, 0));

      await t.tap(find.byType(VoicePress));
      await t.pump(const Duration(milliseconds: 50));
      expect((store.fetched, engines.length), (1, 1));
      store.coming!.complete('/kept/voice.m4a');
      await settle(t);
      expect(engines.single.calls, ['open /kept/voice.m4a', 'play']);
      expect(t.widget<VoiceStrands>(find.byType(VoiceStrands)).playing, isTrue);
      engines.single.value = engines.single.value.copyWith(position: const Duration(seconds: 80));
      await settle(t);
      expect(find.text('1:20'), findsOneWidget);
      expect(t.widget<VoiceStrands>(find.byType(VoiceStrands)).through, .5);

      // Pressed halfway along: from there.
      await t.tapAt(t.getCenter(find.byType(VoiceStrands)));
      expect(engines.single.calls.last, 'seek 80');
      await t.tap(find.byType(VoicePress));
      await settle(t);
      expect(engines.single.calls.last, 'pause');
      await t.tap(find.byType(VoicePress));
      await settle(t);
      expect(engines.single.calls.last, 'play');

      // At its end it is back at its start, and its player let go of.
      engines.single.value = engines.single.value.copyWith(playing: false, position: const Duration(seconds: 160));
      await settle(t);
      expect(engines.single.calls.last, 'release');
      expect(find.text('2:40'), findsOneWidget, reason: 'the player knows how long it is');
      expect(t.widget<VoiceStrands>(find.byType(VoiceStrands)).through, 0);
    });

    testWidgets('one played stops the one playing, and leaving lets go of it', (t) async {
      final sheet = await loadSheet(t);
      final a = file(), b = file(), shape = VoiceShape.of([.4], const Duration(seconds: 4));
      store.local.addAll({a.id: '/kept/a.m4a', b.id: '/kept/b.m4a'});
      await pumpScreen(t, sheet, Column(children: [drawn(message(a, shape: shape)), drawn(message(b, id: 'two', shape: shape))]), AppState());
      await t.tap(find.byType(VoicePress).first);
      await settle(t);
      await t.tap(find.byType(VoicePress).last);
      await settle(t);
      expect(engines.first.calls, containsAllInOrder(['play', 'pause', 'release']));
      expect(engines.last.calls, ['open /kept/b.m4a', 'play']);
      await t.pumpWidget(const SizedBox());
      await t.pump();
      expect(engines.last.calls.last, 'release');
    });

    testWidgets('one that can\'t be played says so, and can be tried again', (t) async {
      final sheet = await loadSheet(t);
      final f = file();
      store.local[f.id] = '/kept/a.m4a';
      VideoEngine.make = () => FakeVideoEngine(fails: true);
      await pumpScreen(t, sheet, Center(child: drawn(message(f, shape: VoiceShape.of([.4], const Duration(seconds: 4))))), AppState());
      await t.tap(find.byType(VoicePress));
      await settle(t);
      expect(find.textContaining('can\'t be played here'), findsOneWidget);
      expect(t.widget<VoicePress>(find.byType(VoicePress)).busy, isFalse);
      await t.pump(const Duration(seconds: 10));
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('one that came without a shape is not opened until it is played, and then takes its own', (t) async {
      final sheet = await loadSheet(t);
      final f = file(), decoded = <String>[];
      store.local[f.id] = _wav(dir).path;
      RecordingPlayback.opensHereForTest = true;
      messenger.setMockMethodCallHandler(const MethodChannel('ghost/scribe'), (call) async {
        final a = call.arguments as Map;
        decoded.add('${call.method} ${a['path']}');
        File(a['out'] as String).writeAsBytesSync(File(a['path'] as String).readAsBytesSync().sublist(44));
        return {'rate': 8000, 'channels': 1};
      });
      await pumpScreen(t, sheet, Center(child: drawn(message(f))), AppState());
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      expect(find.text('Voice message'), findsOneWidget);
      expect(find.byType(VoiceStrands), findsNothing);
      expect(decoded, isEmpty);

      await t.tap(find.byType(VoicePress));
      for (var i = 0; i < 100 && HeardShapes.of('file ${f.id}') == null; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump();
      }
      await settle(t);
      expect(decoded, ['decode ${store.local[f.id]}']);
      expect(shapeOf(t).levels.first, 0);
      expect(shapeOf(t).levels.last, 1);
      expect(shapeOf(t).seconds, 2);
      await t.pumpWidget(const SizedBox());
      await t.pump();
    });
  });
}
