// Local AI through Ollama on this computer (lib/claude/local_models.dart): downloading a model, choosing it and
// chatting. A small server on this machine plays Ollama, and cloud models are refused.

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
import 'package:ghost_messaging/claude/uplink_project.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/ui/assistant/assistant_tasks.dart';
import 'package:ghost_messaging/ui/assistant/claude_ui.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/assistant/local_picker.dart';
import '../support/list_harness.dart';

class _Fake extends Ollama {
  final tags = <String>{};
  final turns = <List<Map<String, String>>>[];
  final contexts = <int?>[];
  final finish = Completer<void>();
  Completer<void>? answering;
  @override
  Future<Set<String>> installed() async => tags;
  @override
  Future<void> pull(String tag, ValueChanged<String> progress) async {
    progress('42%');
    await finish.future;
    tags.add(tag);
  }

  @override
  Future<String> answer(String body, {bool Function()? wanted}) async {
    final request = jsonDecode(body) as Map;
    turns.add([for (final m in request['messages'] as List) (m as Map).cast<String, String>()]);
    contexts.add(request['options']?['num_ctx']);
    if (answering case final gate?) await gate.future;
    return 'hello';
  }
}

class _Interrupted extends _Fake {
  int checks = 0, cancelled = 0;

  @override
  Future<Set<String>> installed() async {
    if (++checks == 1) throw StateError('Ollama is offline');
    return tags;
  }

  @override
  void cancel() {
    cancelled++;
    finish.completeError(StateError('Download cancelled'));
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
      const tag = Ollama.summaryTag;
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
            if (chats >= 1) {
              final request = jsonDecode(body) as Map;
              expect(request['think'], isFalse);
              expect(request['options']['num_ctx'], 2048);
              expect(request['options']['num_thread'], chats == 1 ? null : 2);
              expect(request['options']['num_batch'], chats == 1 ? null : 256);
              expect(request['messages'].last['content'], 'Sam: test');
            }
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
      expect(await api.summarize('Summarize', 'Sam: test'), 'ab');
      expect(await api.summarize('Summarize', 'Sam: test', threads: 2), 'ab');
      remote = true;
      await expectLater(api.summarize('Summarize', 'Never sent'), throwsStateError);
      await expectLater(api.chat(tag, []), throwsStateError);
      await expectLater(api.chat('unknown:cloud', []), throwsStateError);
      expect(chats, 3);
    }, _RealHttp()),
  );
  test('thread context is isolated and Stop suppresses late answers', () async {
    final dm = ClaudeDm(AppClaudeDmPort(null, Assistant.local), assistant: Assistant.local);
    final api = _Fake();
    final runner = LocalRunner(dm, api)..start();
    addTearDown(runner.stop);
    final id = await dm.write('first', model: localModels.first.tag);
    await Future<void>.delayed(Duration.zero);
    expect(dm.stateOf(id).status, ClaudeTaskStatus.done);
    await dm.write('next', root: id);
    await Future<void>.delayed(Duration.zero);
    expect(api.turns.last.map((m) => m['content']), ['first', 'hello', 'next']);
    api.answering = Completer<void>();
    final other = await dm.write('other', model: localModels.first.tag);
    await dm.stop(other);
    api.answering!.complete();
    await Future<void>.delayed(Duration.zero);
    expect(api.turns.last.single['content'], 'other');
    expect(dm.threadOf(other), isEmpty);
    expect(dm.stateOf(other).status, ClaudeTaskStatus.stopped);
    expect(dm.owed, 0);
    final unknown = await dm.write('never sent', model: 'unknown:cloud');
    await dm.running.settled;
    expect(dm.stateOf(unknown).status, ClaudeTaskStatus.failed);
    expect(api.turns.length, 3);
  });
  test('a task naming Uplink gets the project guide as a system message, with room for it; others none', () async {
    final dm = ClaudeDm(AppClaudeDmPort(null, Assistant.local), assistant: Assistant.local);
    final api = _Fake();
    final runner = LocalRunner(dm, api)..start();
    addTearDown(runner.stop);
    await dm.write("I'd like to build an Uplink plugin that sorts receipts", model: localModels.first.tag);
    await Future<void>.delayed(Duration.zero);
    expect(api.turns.last.first['role'], 'system');
    expect(api.turns.last.first['content'], UplinkProject.guide(push: false, prs: false));
    expect(api.turns.last.first['content'], contains('Pushing is disabled'));
    expect(api.turns.last[1]['content'], contains('Uplink plugin'));
    expect(api.contexts.last, 8192);
    await dm.write('Write a haiku about rain', model: localModels.first.tag);
    await Future<void>.delayed(Duration.zero);
    expect(api.turns.last.map((m) => m['role']), ['user']);
    expect(api.contexts.last, isNull);
  });
  testWidgets('retrying a failed model check and cancelling at both stages preserves the selection', (tester) async {
    final current = localModels[1];
    final api = _Interrupted()..tags.add(current.tag);
    final library = ModelLibrary(api);
    addTearDown(library.dispose);
    final choices = <String>[];
    final pick = InboxPick(id: 'local', title: 'Local models', options: const [], value: current.tag, pick: choices.add);
    const host = ValueKey('local-picker-host');
    await pumpScreen(tester, await loadSheet(tester), const SizedBox(key: host), AppState());
    final closed = showLocalPicker(tester.element(find.byKey(host)), pick, library);
    await settle(tester);
    Future<void> press(String label) async {
      await tester.tap(find.text(label).first);
      await settle(tester);
    }

    expect(find.text('Ollama is offline'), findsOneWidget);
    await press('Retry');
    expect(api.checks, 2);
    expect(find.text('Retry'), findsNothing);
    expect(find.textContaining('Selected'), findsOneWidget);
    final confirm = 'Download ${localModels.first.size}';
    await press('Download');
    expect(find.text(confirm), findsOneWidget);
    await press('Cancel');
    expect(find.text(confirm), findsNothing);
    expect(api.cancelled, 0);
    await press('Download');
    await press(confirm);
    expect(find.textContaining('42%'), findsOneWidget);
    await press('Cancel');
    expect(api.cancelled, 1);
    expect(find.text('Download cancelled'), findsOneWidget);
    await press('Retry');
    expect(find.text('Download cancelled'), findsNothing);
    expect(find.textContaining('Selected'), findsOneWidget);
    await press('Close');
    await closed;
    expect(choices, isEmpty);
    expect(library.installed, {current.tag});
    expect(find.text('Local models'), findsNothing);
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
        final api = _Fake();
        ClaudeNetwork.localApiForTest = api;
        ClaudeNetwork.startApp(app);
        final n = ClaudeNetwork.local;
        expect(ClaudeNetwork.visible, isNot(contains(n)));
        app.setFlag(ClaudeNetwork.localFlag, true);
        expect(ClaudeNetwork.visible, contains(n));
        expect(n.canSendFiles, isFalse);
        final size = wide ? const Size(1060, 780) : const Size(360, 710);
        await pumpScreen(
          tester,
          sheet,
          InboxChatScreen(network: n, chatId: n.id),
          app,
          size: size,
          theme: wide ? 'dark' : 'light',
        );
        // The same Uplink starters as Claude and Codex, behind their chip; the mark in Local AI's own green.
        expect(find.byKey(const ValueKey('uplink-prompts')), findsOneWidget);
        final mark = tester.widget<ClaudeMark>(find.descendant(of: find.byType(AssistantTasks), matching: find.byType(ClaudeMark)));
        expect(mark.color, wide ? const Color(0xFF34C48A) : const Color(0xFF168364));
        expect(assistantColor(Assistant.local), localGreen);
        if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/local-splash-$wide.png'));
        final chip = find.byKey(const ValueKey('pick-local-model'));
        expect(chip, findsOneWidget);
        expect(find.byKey(const ValueKey('pick-effort')), findsNothing);
        await tester.tap(chip);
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
        await tester.tap(find.text('Use').first);
        await settle(tester);
        expect(n.pickedModel, localModels.first.tag);
      },
    );
  }
}
