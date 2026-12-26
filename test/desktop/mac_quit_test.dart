// Quitting on a computer waits for unsaved work (lib/desktop/mac_quit.dart), but a service that fails or hangs can't
// hold it up forever.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/ai/qwen.dart';
import 'package:ghost_messaging/desktop/mac_quit.dart';
import 'package:ghost_messaging/desktop/main.dart';
import 'package:ghost_messaging/desktop/store.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/standalone.dart';
import 'package:ghost_messaging/voice/recorder.dart';
import 'package:ghost_messaging/voice/space_history.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  test('a Mac quit waits for the pending settings snapshot', () async {
    final dir = await Directory.systemTemp.createTemp('quit-prefs-');
    addTearDown(() => dir.delete(recursive: true));
    final store = DeskStore(dir);
    unawaited(store.savePrefs({'setting': 'one'}));
    unawaited(store.savePrefs({'setting': 'two'}));
    expect(await MacQuit([store.flushPrefs]).request(), AppExitResponse.exit);
    expect(await DeskStore(dir).prefs(), {'setting': 'two'});
  });

  testWidgets('a failing or stuck service cannot hang quit or skip the others', (tester) async {
    final stuck = Completer<void>();
    var started = false;
    final quit = MacQuit([
      () => throw StateError('offline'),
      () {
        started = true;
        return stuck.future;
      },
    ]);
    final done = quit.request();
    expect(started, isTrue);
    await tester.pump(const Duration(seconds: 6));
    expect(await done, AppExitResponse.exit);
    stuck.complete();
    await tester.pump();
  });

  // First of the tests that attach one: Windows and Linux attach none before.
  testWidgets('a quit waits for what was opened later, attached before or not', (tester) async {
    for (final attached in [false, true]) {
      final kept = Completer<void>();
      var asked = 0;
      if (attached) MacQuit([() async => asked++]).attach();
      MacQuit.also(() {
        asked++;
        return kept.future;
      });
      AppExitResponse? reply;
      unawaited(binding.handleRequestAppExit().then((answer) => reply = answer));
      await tester.pump();
      expect(asked, attached ? 2 : 1);
      expect(reply, isNull);
      kept.complete();
      await tester.pump();
      expect(reply, AppExitResponse.exit);
    }
  });

  testWidgets('Flutter quit requests share a single drain and wait for the final close', (tester) async {
    var sent = 0, finished = 0;
    final closed = Completer<void>();
    MacQuit([
      () {
        sent++;
        return closed.future;
      },
    ]).attach();
    final replies = Future.wait([
      for (var i = 0; i < 2; i++)
        binding.handleRequestAppExit().then((reply) {
          finished++;
          return reply;
        }),
    ]);
    await tester.pump();
    expect(sent, 1);
    expect(finished, 0);
    closed.complete();
    await tester.pump();
    expect(await replies, [AppExitResponse.exit, AppExitResponse.exit]);
  });

  testWidgets('a computer of its own quits with its long record written', (tester) async {
    final dir = Directory.systemTemp.createTempSync('quit-record-');
    final record = File('${dir.path}/standalone/standalone.json');
    final appFolder = AppAccountProfiles.appFolder;
    final modelFolder = Qwen.folder;
    final recorder = CallRecorder.folderForTest;
    final node = Net.p2pNode;
    final http = HttpOverrides.current;
    final previous = Sms.calls;
    final standalone = Sms.standalone, texts = Sms.phoneTexts;
    DesktopLaunch? started;
    CallRecorder.folderForTest = Directory('${dir.path}/recordings');
    addTearDown(() {
      started?.desktop.calls.dispose();
      started?.desktop.link.dispose();
      Sms.calls = previous;
      Sms.standalone = standalone;
      Sms.phoneTexts = texts;
      HttpOverrides.global = http;
      Net.p2pNode = node;
      AppAccountProfiles.appFolder = appFolder;
      CallRecorder.folderForTest = recorder;
      Qwen.folder = modelFolder;
      dir.deleteSync(recursive: true);
    });
    late final String left;
    final asked = Stopwatch();
    // Linux and Windows attach none of their own, and the quit of the test before this one is over.
    MacQuit([]).attach();
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      // First asked for in here: made in the test's own time, its part of a quit would never be over.
      SpaceHistory.instance.dirForTest = null;
      final before = StandaloneCalls(record.parent, keychain: false);
      await before.load();
      await before.invokeMethod<void>('setPref', {'key': 'cold', 'value': 'q' * 300000});
      await before.flushed();
      await before.chats.close();
      await desktopMain(
        folder: dir.path,
        updates: false,
        peers: const [],
        bonjour: false,
        startServices: (launch) async {
          started = launch;
          Sms.calls.invokeMethod<void>('setPref', {'key': 'theme', 'value': 'light'});
          // The app ends as this is answered.
          asked.start();
          expect(await binding.handleRequestAppExit(), AppExitResponse.exit);
          left = record.readAsStringSync();
          asked.stop();
          return () {};
        },
      );
    });
    expect((jsonDecode(left) as Map)['prefs'], containsPair('theme', 'light'));
    expect(asked.elapsed, lessThan(const Duration(seconds: 5)), reason: 'waited for, not given up on');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });
}
