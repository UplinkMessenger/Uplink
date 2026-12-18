import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/claude/assistant.dart';
import 'package:ghost_messaging/claude/claude_dm.dart';
import 'package:ghost_messaging/claude/claude_network.dart';
import 'package:ghost_messaging/claude/local_models.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/ui/inbox_ui.dart';
import 'package:ghost_messaging/ui/local_picker.dart';
import 'support/list_harness.dart';

class _Fake extends Ollama {
  final tags = <String>{};
  final turns = <List<Map<String, String>>>[];
  final finish = Completer<void>();
  @override
  Future<Set<String>> installed() async => tags;
  @override
  Future<void> pull(String tag, ValueChanged<String> progress) async {
    progress('42%');
    await finish.future;
    tags.add(tag);
  }

  @override
  Future<String> chat(String tag, List<Map<String, String>> messages) async {
    turns.add(messages);
    return 'hello';
  }
}

class _RealHttp extends HttpOverrides {}

void main() {
  setUpAll(() async {
    await (FontLoader('Inter Variable')..addFont(
          File(
            'assets/fonts/InterVariable-latin.ttf',
          ).readAsBytes().then(ByteData.sublistView),
        ))
        .load();
  });
  test(
    'loopback API checks installed models, streams pull and chat and rejects cloud models',
    () => HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final api = Ollama(port: server.port);
      final tag = localModels.first.tag;
      var remote = false;
      var chats = 0;
      server.listen((r) async {
        final body = await utf8.decoder.bind(r).join();
        if (body.isNotEmpty) expect(jsonDecode(body)['model'], tag);
        final res = r.response;
        switch (r.uri.path) {
          case '/api/tags':
            res.write(
              jsonEncode({
                'models': [
                  {'name': tag},
                ],
              }),
            );
          case '/api/show':
            res.write(remote ? ' {"remote_host":"cloud"}' : '{}');
          case '/api/pull':
            res.writeln('{"completed":1,"total":4}');
            res.writeln('{"status":"success"}');
          case '/api/chat':
            chats++;
            res.writeln('{"message":{"content":"a"}}');
            res.writeln('{"message":{"content":"b"},"done":true}');
          default:
            fail(r.uri.path);
        }
        await res.close();
      });
      final progress = <String>[];
      await api.pull(tag, progress.add);
      expect(progress, ['25%']);
      expect(await api.chat(tag, []), 'ab');
      remote = true;
      await expectLater(api.chat(tag, []), throwsStateError);
      await expectLater(api.chat('unknown:cloud', []), throwsStateError);
      expect(chats, 1);
    }, _RealHttp()),
  );
  test('thread context is isolated and Stop suppresses late answers', () async {
    final dm = ClaudeDm(AppClaudeDmPort(null, Assistant.local));
    final api = _Fake();
    final runner = LocalRunner(dm, api)..start();
    addTearDown(runner.stop);
    final id = dm.write('first', model: localModels.first.tag);
    await Future<void>.delayed(Duration.zero);
    expect(dm.stateOf(id).status, ClaudeTaskStatus.done);
    dm.write('next', root: id);
    await Future<void>.delayed(Duration.zero);
    expect(api.turns.last.map((m) => m['content']), ['first', 'hello', 'next']);
    final other = dm.write('other');
    dm.say(dm.stateOf(other).copyWith(status: ClaudeTaskStatus.stopped));
    await Future<void>.delayed(Duration.zero);
    expect(api.turns.last.single['content'], 'other');
    expect(dm.threadOf(other), isEmpty);
    expect(dm.owed, 0);
  });
  for (final wide in [true, false]) {
    testWidgets(
      'model selector confirms, downloads and selects on ${wide ? 'desktop' : 'narrow'}',
      (tester) async {
        final sheet = await loadSheet(tester);
        ListPhone(const []).install();
        Inbox.instance = Inbox.of(const []);
        addTearDown(() {
          ClaudeNetwork.debugReset();
          Inbox.instance = null;
        });
        final app = AppState()..set('theme', wide ? 'dark' : 'light');
        ClaudeNetwork.startApp(app);
        final n = ClaudeNetwork.local;
        expect(ClaudeNetwork.visible, isNot(contains(n)));
        app.setFlag(ClaudeNetwork.localFlag, true);
        expect(ClaudeNetwork.visible, contains(n));
        expect(n.canSendFiles, isFalse);
        final api = _Fake();
        final library = ModelLibrary(api);
        final size = wide ? const Size(1060, 780) : const Size(360, 710);
        await pumpScreen(
          tester,
          sheet,
          InboxChatScreen(network: n, chatId: n.id),
          app,
          size: size,
          theme: wide ? 'dark' : 'light',
        );
        final chip = find.byKey(const ValueKey('pick-local-model'));
        expect(chip, findsOneWidget);
        showLocalPicker(tester.element(chip), n.localPick, library);
        await settle(tester);
        expect(find.text(localModels.first.description), findsOneWidget);
        if (autoUpdateGoldenFiles) {
          await expectLater(
            find.byType(WidgetsApp),
            matchesGoldenFile('../build/local-$wide.png'),
          );
        }
        await tester.tap(find.text('Download').first);
        await settle(tester);
        await tester.tap(find.text('Download 523 MB'));
        await settle(tester);
        expect(find.textContaining('42%'), findsOneWidget);
        api.finish.complete();
        await settle(tester);
        n.models.installed = library.installed;
        await tester.tap(find.text('Use').first);
        await settle(tester);
        expect(n.pickedModel, localModels.first.tag);
      },
    );
  }
}
