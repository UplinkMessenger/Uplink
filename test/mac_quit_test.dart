import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/desktop/mac_quit.dart';
import 'package:ghost_messaging/desktop/store.dart';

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
}
