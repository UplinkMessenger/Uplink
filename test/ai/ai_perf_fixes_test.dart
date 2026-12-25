// Speed fixes of the on-device AI that must not come undone: a loaded model stays loaded, a cancelled summary stops at
// once, background summaries keep their rests, and a recording's levels are never read from disk synchronously.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ai/qwen.dart';
import 'package:ghost_messaging/ai/qwen_files_io.dart' as qwen_files;
import 'package:ghost_messaging/ai/summary_pacer.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/claude/local_models.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/ai/local_ai.dart';
import 'package:ghost_messaging/perf/profile.dart';
import 'package:ghost_messaging/tldr/dashboard.dart';
import 'package:ghost_messaging/voice/recorder.dart';
import 'package:llamadart/llamadart.dart';

import '../support/list_harness.dart' show ListPhone;

class _CountingHttpOverrides extends HttpOverrides {
  int clientsCreated = 0;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    clientsCreated++;
    return super.createHttpClient(context);
  }
}

class _FakeLlamaEngine extends Fake implements LlamaEngine {
  _FakeLlamaEngine({this.onCreate});

  final Stream<LlamaCompletionChunk> Function(List<LlamaChatMessage> messages)? onCreate;
  int generateCalls = 0;
  int cancelCalls = 0;
  int disposeCalls = 0;
  StreamController<LlamaCompletionChunk>? _active;

  @override
  Stream<LlamaCompletionChunk> create(
    List<LlamaChatMessage> messages, {
    GenerationParams? params,
    List<ToolDefinition>? tools,
    ToolChoice? toolChoice,
    bool parallelToolCalls = false,
    bool enableThinking = true,
    Map<String, dynamic>? chatTemplateKwargs,
    String? sourceLangCode,
    String? targetLangCode,
    DateTime? templateNow,
    Map<String, dynamic>? responseFormat,
  }) {
    generateCalls++;
    final custom = onCreate;
    if (custom != null) return custom(messages);
    return Stream.value(_chunk('{"replies":["Sounds good","On my way","See you at 7"]}'));
  }

  Stream<LlamaCompletionChunk> startControlled() {
    final c = _active = StreamController<LlamaCompletionChunk>();
    return c.stream;
  }

  void emitText(String text) => _active?.add(_chunk(text));

  @override
  void cancelGeneration() {
    cancelCalls++;
    final c = _active;
    _active = null;
    if (c != null && !c.isClosed) unawaited(c.close());
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    cancelGeneration();
  }
}

LlamaCompletionChunk _chunk(String text) => LlamaCompletionChunk(
  id: 'test-chunk',
  object: 'chat.completion.chunk',
  created: 0,
  model: 'test',
  choices: [
    LlamaCompletionChunkChoice(
      index: 0,
      delta: LlamaCompletionChunkDelta(content: text),
    ),
  ],
);

/// IOOverrides that fails the test immediately if any synchronous disk I/O
/// method is invoked on [File] or [RandomAccessFile], and optionally pauses the
/// first async [RandomAccessFile.length] call on [gate] to verify overlap drops.
base class _AsyncOnlyDisk extends IOOverrides {
  _AsyncOnlyDisk({this.gate, this.onLengthStarted});

  final Completer<void>? gate;
  final void Function()? onLengthStarted;
  int lengthCalls = 0;
  int openCalls = 0;
  int closeCalls = 0;
  bool _gatedOnce = false;

  @override
  File createFile(String path) => _AsyncOnlyFile(super.createFile(path), this);
}

class _AsyncOnlyFile implements File {
  _AsyncOnlyFile(this._inner, this._disk);
  final File _inner;
  final _AsyncOnlyDisk _disk;

  @override
  String get path => _inner.path;

  @override
  Future<bool> exists() => _inner.exists();

  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) async {
    _disk.openCalls++;
    return _AsyncOnlyRaf(await _inner.open(mode: mode), _disk);
  }

  @override
  bool existsSync() => throw StateError('sync existsSync called during readAsync');

  @override
  int lengthSync() => throw StateError('sync lengthSync called during readAsync');

  @override
  RandomAccessFile openSync({FileMode mode = FileMode.read}) => throw StateError('sync openSync called during readAsync');

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnsupportedError('Unexpected File call: ${invocation.memberName}');
}

class _AsyncOnlyRaf implements RandomAccessFile {
  _AsyncOnlyRaf(this._inner, this._disk);
  final RandomAccessFile _inner;
  final _AsyncOnlyDisk _disk;

  @override
  String get path => _inner.path;

  @override
  Future<int> length() async {
    _disk.lengthCalls++;
    if (_disk.gate != null && !_disk._gatedOnce) {
      _disk._gatedOnce = true;
      _disk.onLengthStarted?.call();
      await _disk.gate!.future;
    }
    return _inner.length();
  }

  @override
  Future<RandomAccessFile> setPosition(int position) async {
    await _inner.setPosition(position);
    return this;
  }

  @override
  Future<Uint8List> read(int count) => _inner.read(count);

  @override
  Future<int> readInto(List<int> buffer, [int start = 0, int? end]) => _inner.readInto(buffer, start, end);

  @override
  Future<void> close() async {
    _disk.closeCalls++;
    await _inner.close();
  }

  @override
  int lengthSync() => throw StateError('sync lengthSync called during readAsync');

  @override
  void setPositionSync(int position) => throw StateError('sync setPositionSync called during readAsync');

  @override
  Uint8List readSync(int count) => throw StateError('sync readSync called during readAsync');

  @override
  int readIntoSync(List<int> buffer, [int start = 0, int? end]) => throw StateError('sync readIntoSync called during readAsync');

  @override
  void closeSync() => throw StateError('sync closeSync called during readAsync');

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnsupportedError('Unexpected RandomAccessFile call: ${invocation.memberName}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Qwen resident model preservation, cooldown and cancellation', () {
    setUp(() {
      Qwen.debugInference = true;
      Qwen.debugAsk = null;
      Qwen.debugLoadEngine = null;
      qwen_files.debugOllamaFactory = null;
      Qwen.instance.debugReset();
      LocalAi.instance.debugReset();
    });

    tearDown(() {
      Qwen.debugLoadEngine = null;
      Qwen.debugAsk = null;
      Qwen.debugInference = null;
      qwen_files.debugOllamaFactory = null;
      qwen_files.resetOllama();
      Qwen.instance.debugReset();
      LocalAi.instance.debugReset();
    });

    test('Ollama summary does not unload a resident llama.cpp model', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        var tagsCalls = 0, showCalls = 0, chatCalls = 0;
        final keepAlives = <Object?>[];
        server.listen((req) async {
          final body = await utf8.decoder.bind(req).join();
          final res = req.response;
          switch (req.uri.path) {
            case '/api/tags':
              tagsCalls++;
              res.write(jsonEncode({'models': [{'name': Ollama.summaryTag}]}));
            case '/api/show':
              showCalls++;
              res.write('{}');
            case '/api/chat':
              chatCalls++;
              final payload = jsonDecode(body) as Map;
              keepAlives.add(payload['keep_alive']);
              res.writeln('{"message":{"content":"Summary #$chatCalls."},"done":true}');
            default:
              fail('Unexpected path: ${req.uri.path}');
          }
          await res.close();
        });

        var loads = 0;
        late _FakeLlamaEngine fakeEngine;
        Qwen.debugLoadEngine = (model, params) async {
          loads++;
          return fakeEngine = _FakeLlamaEngine();
        };
        qwen_files.debugOllamaFactory = () => Ollama(port: server.port, metadataTtl: Ollama.defaultMetadataTtl);
        Qwen.instance.debugReset(state: QwenState.ready, model: QwenModel.qwen25, ollama: true);

        // Load llama.cpp via a non-summary request.
        final replies1 = await Qwen.instance.replies('Maya: Still on for 7?');
        expect(replies1, ['Sounds good', 'On my way', 'See you at 7']);
        expect(loads, 1);
        expect(fakeEngine.disposeCalls, 0);
        expect(Qwen.instance.debugLoadedModel, QwenModel.qwen25);

        // Run multiple Ollama summaries: resident llama.cpp must NOT be evicted.
        expect(await Qwen.instance.summarize('Maya: Meeting moved to 4 PM.'), 'Summary #1.');
        expect(await Qwen.instance.summarize('Sam: Bringing slides.'), 'Summary #2.');
        expect(fakeEngine.disposeCalls, 0, reason: 'Ollama summary must never evict resident llama.cpp');
        expect(Qwen.instance.debugLoadedModel, QwenModel.qwen25);
        expect(tagsCalls, 1);
        expect(showCalls, 1);
        expect(chatCalls, 2);
        expect(keepAlives, ['3m', '3m']);

        // Subsequent reply reuses the already-resident llama.cpp engine without reloading.
        final replies2 = await Qwen.instance.replies('Maya: See you there?');
        expect(replies2, ['Sounds good', 'On my way', 'See you at 7']);
        expect(loads, 1);
        expect(fakeEngine.disposeCalls, 0);
      }, _CountingHttpOverrides());
    });

    test('non-summary model load failures observe cooldown before retrying', () async {
      var now = DateTime(2026, 12, 22, 12, 0);
      var loadAttempts = 0;
      var shouldFail = true;
      Qwen.debugLoadEngine = (model, params) async {
        loadAttempts++;
        if (shouldFail) throw StateError('corrupt GGUF');
        return _FakeLlamaEngine();
      };
      Qwen.instance.debugReset(state: QwenState.ready, model: QwenModel.qwen25);

      await withClock(Clock(() => now), () async {
        // First failure triggers cooldown; repeated prompts during cooldown do not retry load.
        expect(await Qwen.instance.replies('Maya: Hi?'), isNull);
        expect(await Qwen.instance.replies('Maya: Hello?'), isNull);
        expect(await Qwen.instance.topic('Maya: Planning dinner'), isNull);
        expect(loadAttempts, 1);
        expect(Qwen.instance.summaryFailure, isNull);

        // Still inside cooldown.
        now = now.add(Qwen.loadRetryCooldown - const Duration(seconds: 1));
        expect(await Qwen.instance.replies('Maya: Still there?'), isNull);
        expect(loadAttempts, 1);

        // Once cooldown elapses, loading retries cleanly and succeeds.
        shouldFail = false;
        now = now.add(const Duration(seconds: 1));
        expect(await Qwen.instance.replies('Maya: Ready now?'), ['Sounds good', 'On my way', 'See you at 7']);
        expect(loadAttempts, 2);
      });
    });

    test('TldrWeek.stop cancels active llama.cpp generation without setting summaryFailure', () async {
      final started = Completer<void>();
      late _FakeLlamaEngine engine;
      Qwen.debugLoadEngine = (model, params) async {
        engine = _FakeLlamaEngine(
          onCreate: (_) {
            final stream = engine.startControlled();
            if (!started.isCompleted) started.complete();
            return stream;
          },
        );
        return engine;
      };
      Qwen.instance.debugReset(state: QwenState.ready, model: QwenModel.qwen25);
      final app = AppState();
      final now = DateTime(2026, 12, 22, 13, 0);
      final phone = ListPhone([
        {
          'id': 1,
          'people': [ListPhone.person('n1', 'Maya')],
          'date': now.subtract(const Duration(minutes: 5)).millisecondsSinceEpoch,
          'muted': false,
          'archived': false,
          'blocked': false,
          'snippet': '',
          'unread': false,
        },
      ])..install();
      phone.messages[1] = [
        {
          'id': 10,
          'date': now.subtract(const Duration(minutes: 5)).millisecondsSinceEpoch,
          'kind': 'sms',
          'body': 'Can we reschedule Friday dinner to 8pm?',
          'address': 'n1',
          'state': 'received',
          'outgoing': false,
        },
      ];
      Inbox.instance = Inbox.of([]);
      final week = TldrWeek(app, clock: () => now);
      addTearDown(() {
        week.dispose();
        Inbox.instance = null;
      });

      final run = week.scan();
      await started.future.timeout(const Duration(seconds: 5));
      engine.emitText('Partial ');
      week.stop();
      await run.timeout(const Duration(seconds: 5));

      expect(engine.cancelCalls, greaterThanOrEqualTo(1));
      expect(week.stopped, isTrue);
      expect(week.running, isFalse);
      expect(Qwen.instance.summaryFailure, isNull);
    });

    test('cancelling an active Ollama summary aborts immediately without setting summaryFailure', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final chatStarted = Completer<void>();
        var chatCalls = 0;
        server.listen((req) async {
          await utf8.decoder.bind(req).join();
          final res = req.response;
          switch (req.uri.path) {
            case '/api/tags':
              res.write(jsonEncode({'models': [{'name': Ollama.summaryTag}]}));
              await res.close();
            case '/api/show':
              res.write('{}');
              await res.close();
            case '/api/chat':
              chatCalls++;
              if (chatCalls == 1) {
                res.writeln('{"message":{"content":"Partial"}}');
                await res.flush();
                if (!chatStarted.isCompleted) chatStarted.complete();
                // Keep stream open until client aborts.
                try {
                  await res.done;
                } catch (_) {}
              } else {
                res.writeln('{"message":{"content":"Fresh summary."},"done":true}');
                await res.close();
              }
          }
        });

        qwen_files.debugOllamaFactory = () => Ollama(port: server.port, metadataTtl: Ollama.defaultMetadataTtl);
        Qwen.instance.debugReset(state: QwenState.ready, model: QwenModel.qwen25, ollama: true);

        var want = true;
        final pending = Qwen.instance.summarize('Maya: Long thread to cancel.', wanted: () => want);
        await chatStarted.future.timeout(const Duration(seconds: 5));
        want = false;
        Qwen.instance.cancelUnwanted();
        expect(await pending.timeout(const Duration(seconds: 5)), isNull);
        expect(Qwen.instance.summaryFailure, isNull, reason: 'cancellation must not poison summaryFailure');

        // Next summary recovers cleanly.
        expect(await Qwen.instance.summarize('Maya: Next thread.'), 'Fresh summary.');
      }, _CountingHttpOverrides());
    });
  });

  group('Ollama client reuse, metadata cache, cancellation and remote_host guard', () {
    test('reuses HttpClient and caches /tags + /show across repeated summaries while preserving remote_host check', () async {
      final overrides = _CountingHttpOverrides();
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        var tagsCalls = 0, showCalls = 0, chatCalls = 0;
        var remoteShow = false;
        var remoteTag = false;
        var failChat = false;
        final keepAlives = <Object?>[];

        server.listen((req) async {
          final body = await utf8.decoder.bind(req).join();
          final res = req.response;
          switch (req.uri.path) {
            case '/api/tags':
              tagsCalls++;
              res.write(jsonEncode({
                'models': [
                  {'name': Ollama.summaryTag, if (remoteTag) 'remote_host': 'cloud.invalid'},
                  {'name': localModels.first.tag},
                ],
              }));
            case '/api/show':
              showCalls++;
              res.write(remoteShow ? '{"remote_host":"cloud.invalid"}' : '{}');
            case '/api/chat':
              chatCalls++;
              final payload = jsonDecode(body) as Map;
              if (payload['model'] == Ollama.summaryTag) keepAlives.add(payload['keep_alive']);
              if (failChat) {
                res.statusCode = 500;
                res.writeln('{"error":"server busy"}');
              } else {
                res.writeln('{"message":{"content":"ok-$chatCalls"},"done":true}');
              }
            default:
              fail('Unexpected path: ${req.uri.path}');
          }
          await res.close();
        });

        var now = DateTime(2026, 12, 22, 12, 0);
        final api = Ollama(port: server.port, metadataTtl: Ollama.defaultMetadataTtl, clock: () => now);
        addTearDown(() => api.close(force: true));

        // 3 repeated summaries within TTL -> 1 /tags + 1 /show + 1 HttpClient + keep_alive: 3m.
        expect(await api.summarize('Sys', 'Chat 1'), 'ok-1');
        expect(await api.summarize('Sys', 'Chat 2'), 'ok-2');
        expect(await api.summarize('Sys', 'Chat 3'), 'ok-3');
        expect(tagsCalls, 1);
        expect(showCalls, 1);
        expect(chatCalls, 3);
        expect(overrides.clientsCreated, 1);
        expect(keepAlives, ['3m', '3m', '3m']);

        // Switching to a different model misses cache and verifies /show (reusing fresh /tags within TTL).
        expect(await api.chat(localModels.first.tag, [{'role': 'user', 'content': 'hi'}]), 'ok-4');
        expect(showCalls, 2);

        // Switching back to summaryTag verifies /show again and warms summaryTag cache.
        expect(await api.summarize('Sys', 'Chat 5'), 'ok-5');
        expect(showCalls, 3);

        // Error during /api/chat invalidates metadata cache.
        failChat = true;
        await expectLater(api.summarize('Sys', 'Chat fail'), throwsStateError);
        failChat = false;
        expect(await api.summarize('Sys', 'Chat recover'), 'ok-7');
        expect(tagsCalls, 2);
        expect(showCalls, 4);

        // After TTL expires, remote_host on /api/show MUST be rejected and never reach /api/chat.
        now = now.add(Ollama.defaultMetadataTtl + const Duration(seconds: 1));
        remoteShow = true;
        final chatsBeforeRemote = chatCalls;
        await expectLater(api.summarize('Sys', 'Never sent'), throwsStateError);
        expect(chatCalls, chatsBeforeRemote);
        expect(tagsCalls, 3);
        expect(showCalls, 5);

        // Remote model in /api/tags is also rejected before /api/show and /api/chat.
        remoteShow = false;
        remoteTag = true;
        await expectLater(api.summarize('Sys', 'Never sent either'), throwsStateError);
        expect(chatCalls, chatsBeforeRemote);
        expect(tagsCalls, 4);
        expect(showCalls, 5);
      }, overrides);
    });

    test('aborts in-flight /api/chat immediately on cancel() and recovers on next request', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final firstChatHit = Completer<void>();
        var chatCalls = 0;

        server.listen((req) async {
          await utf8.decoder.bind(req).join();
          final res = req.response;
          switch (req.uri.path) {
            case '/api/tags':
              res.write(jsonEncode({'models': [{'name': Ollama.summaryTag}]}));
              await res.close();
            case '/api/show':
              res.write('{}');
              await res.close();
            case '/api/chat':
              chatCalls++;
              if (chatCalls == 1) {
                res.writeln('{"message":{"content":"stuck"}}');
                await res.flush();
                if (!firstChatHit.isCompleted) firstChatHit.complete();
                try {
                  await res.done;
                } catch (_) {}
              } else {
                res.writeln('{"message":{"content":"recovered"},"done":true}');
                await res.close();
              }
          }
        });

        final api = Ollama(port: server.port, metadataTtl: Ollama.defaultMetadataTtl);
        addTearDown(() => api.close(force: true));

        final pending = api.summarize('Sys', 'Slow chat');
        await firstChatHit.future.timeout(const Duration(seconds: 5));
        api.cancel();
        await expectLater(pending.timeout(const Duration(seconds: 5)), throwsA(isA<Object>()));

        // Fresh client succeeds immediately after cancellation.
        expect(await api.summarize('Sys', 'Next chat'), 'recovered');
      }, _CountingHttpOverrides());
    });
  });

  group('SummaryPacer rest preservation & TldrWeek low-content guard', () {
    test('SummaryPacer preserves remaining background rest across manual preemption', () {
      fakeAsync((time) {
        final pacer = SummaryPacer();
        final starts = <(ProfileTask, int)>[];

        void submit(ProfileTask task, Duration work) {
          unawaited(
            pacer.run(task, () async {
              starts.add((task, time.elapsed.inMilliseconds));
              await Future<void>.delayed(work);
              return task.name;
            }),
          );
        }

        // Background task works 6000 ms -> schedules 12000 ms background rest (t=6000..18000).
        submit(ProfileTask.dashboard, const Duration(seconds: 6));
        submit(ProfileTask.prefetch, const Duration(seconds: 1));
        time.elapse(const Duration(seconds: 8));
        expect(starts, [(ProfileTask.dashboard, 0)]);

        // At t=8000 ms (2000 ms into rest, 10000 ms remaining), a fast manual request preempts.
        // Its own rest is 0 ms (< 32 ms work), which MUST NOT erase the remaining 10000 ms rest.
        submit(ProfileTask.manual, const Duration(milliseconds: 10));
        time.elapse(const Duration(milliseconds: 500));
        expect(starts, [(ProfileTask.dashboard, 0), (ProfileTask.manual, 8000)]);

        // Still resting at t=18000 ms (only 9990 ms elapsed since manual finished at 8010 ms).
        time.elapse(const Duration(milliseconds: 9490));
        expect(starts, hasLength(2), reason: 'background prefetch must wait out remaining 10000 ms rest');

        // At t=18010 ms (full 10000 ms remaining rest elapsed after manual finished), prefetch starts.
        time.elapse(const Duration(milliseconds: 20));
        expect(starts, [
          (ProfileTask.dashboard, 0),
          (ProfileTask.manual, 8000),
          (ProfileTask.prefetch, 18010),
        ]);

        time.elapse(const Duration(seconds: 1));
        expect(time.nonPeriodicTimerCount, 0);
      });
    });

    test('TldrWeek skips AI calls for media-only and reaction-only batches', () async {
      final now = DateTime(2026, 12, 22, 13, 0);
      int ago(int minutes) => now.subtract(Duration(minutes: minutes)).millisecondsSinceEpoch;
      final app = AppState();
      final phone = ListPhone([
        for (var i = 1; i <= 4; i++)
          {
            'id': i,
            'people': [ListPhone.person('p$i', 'Person $i')],
            'date': ago(i),
            'muted': false,
            'archived': false,
            'blocked': false,
            'snippet': '',
            'unread': false,
          },
      ])..install();
      // 1: media/attachment-only
      phone.messages[1] = [
        {'id': 1, 'date': ago(10), 'kind': 'mms', 'body': '', 'missing': 'Picture', 'address': 'p1', 'state': 'received', 'outgoing': false},
        {'id': 2, 'date': ago(9), 'kind': 'mms', 'body': '', 'missing': 'Attachment', 'address': 'p1', 'state': 'received', 'outgoing': false},
      ];
      // 2: reaction/emoji-only
      phone.messages[2] = [
        {'id': 3, 'date': ago(8), 'kind': 'sms', 'body': 'lol', 'address': 'p2', 'state': 'received', 'outgoing': false},
        {'id': 4, 'date': ago(7), 'kind': 'sms', 'body': '👍😂', 'address': 'p2', 'state': 'sent', 'outgoing': true},
      ];
      // 3: media + substantive text (MUST still be summarized)
      phone.messages[3] = [
        {'id': 5, 'date': ago(6), 'kind': 'mms', 'body': '', 'missing': 'Picture', 'address': 'p3', 'state': 'received', 'outgoing': false},
        {'id': 6, 'date': ago(5), 'kind': 'sms', 'body': 'Can we move standup to 10am?', 'address': 'p3', 'state': 'received', 'outgoing': false},
      ];
      // 4: regular text (MUST still be summarized)
      phone.messages[4] = [
        {'id': 7, 'date': ago(4), 'kind': 'sms', 'body': 'Shipping the release on Thursday.', 'address': 'p4', 'state': 'received', 'outgoing': false},
      ];

      Inbox.instance = Inbox.of([]);
      LocalAi.instance.debugReset();
      final summarized = <String>[];
      LocalAi.debugCalls = (method, args) async {
        if (method == 'status') return 'available';
        expect(method, 'summarize');
        summarized.add(args['text']! as String);
        return 'Recap ${summarized.length}';
      };
      final week = TldrWeek(app, clock: () => now);
      addTearDown(() {
        week.dispose();
        LocalAi.debugCalls = null;
        LocalAi.instance.debugReset();
        Inbox.instance = null;
      });

      await week.scan();
      expect(week.chats, hasLength(4));
      expect(week.chats.every((c) => c.batches.every((b) => b.attempted)), isTrue);
      expect(summarized, hasLength(2));
      expect(summarized.join('\n'), contains('standup to 10am'));
      expect(summarized.join('\n'), contains('Shipping the release'));
      expect(summarized.join('\n'), isNot(contains('lol')));
    });
  });

  group('RecordingMeter.readAsync non-blocking disk I/O', () {
    test('readAsync matches read identically across edge cases with zero synchronous disk calls', () async {
      final dir = Directory.systemTemp.createTempSync('uplink-meter-async-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final files = {for (final k in ['a', 'b', 'c']) k: '${dir.path}/$k.pcm'};
      final syncMeter = RecordingMeter();
      final asyncMeter = RecordingMeter();
      addTearDown(syncMeter.dispose);
      addTearDown(asyncMeter.dispose);

      var syncNotifies = 0, asyncNotifies = 0;
      syncMeter.addListener(() => syncNotifies++);
      asyncMeter.addListener(() => asyncNotifies++);
      final chance = math.Random(42);
      final disk = _AsyncOnlyDisk();

      Future<void> compare(String step) async {
        final sBefore = syncNotifies, aBefore = asyncNotifies;
        syncMeter.read(files);
        await IOOverrides.runWithIOOverrides(() => asyncMeter.readAsync(files), disk);
        expect(asyncNotifies - aBefore, syncNotifies - sBefore, reason: step);
        expect(asyncMeter.levels.toString(), syncMeter.levels.toString(), reason: step);
        expect(asyncMeter.now.toString(), syncMeter.now.toString(), reason: step);
        expect(asyncMeter.clipped.toString(), syncMeter.clipped.toString(), reason: step);
      }

      void write(String key, int bytes, double loud) {
        final d = Uint8List(bytes);
        for (var i = 0; i + 1 < bytes; i += 2) {
          ByteData.sublistView(d).setInt16(i, ((chance.nextDouble() * 2 - 1) * loud * 32767).round(), Endian.little);
        }
        File(files[key]!).writeAsBytesSync(d, mode: FileMode.append);
      }

      await compare('none there yet');
      write('a', 0, 0);
      await compare('empty');
      for (final (bytes, loud) in [(1, 0.5), (4799, 0.5), (4801, 1.0), (0, 0.0), (48000, 0.3), (9600, 0.0), (3, 0.2)]) {
        write('a', bytes, loud);
        await compare('$bytes bytes');
      }
      expect(asyncMeter.clipped, {'a'});
      syncMeter.clearClip('a');
      asyncMeter.clearClip('a');

      for (var i = 0; i < 40; i++) {
        for (final k in ['a', if (i > 4) 'b', if (i > 12) 'c']) {
          write(k, chance.nextInt(12000), chance.nextInt(4) / 3);
        }
        await compare('iteration $i');
      }
      // Truncation and file path switch.
      (File(files['a']!).openSync(mode: FileMode.append)..truncateSync(10001)).closeSync();
      await compare('truncated');
      files['b'] = '${dir.path}/other.pcm';
      await compare('switched missing');
      write('b', RecordingMeter.piece + RecordingMeter.step * 4, 0.7);
      await compare('switched multi-piece');
      expect(asyncMeter.levels['b']!.length, greaterThan(100));
      await asyncMeter.clearAsync();
    });

    test('readAsync drops overlapping ticks while in flight and clearAsync drains cleanly', () async {
      final dir = Directory.systemTemp.createTempSync('uplink-meter-overlap-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/me.pcm';
      void appendStep(int amplitude) {
        final d = Int16List(RecordingMeter.step)..fillRange(0, RecordingMeter.step, amplitude);
        File(path).writeAsBytesSync(d.buffer.asUint8List(), mode: FileMode.append);
      }

      appendStep(12000);
      final files = {'me': path};
      final gate = Completer<void>();
      final started = Completer<void>();
      final disk = _AsyncOnlyDisk(gate: gate, onLengthStarted: () => started.complete());
      final meter = RecordingMeter();
      addTearDown(meter.dispose);

      // Start first async read; it blocks on length().
      final first = IOOverrides.runWithIOOverrides(() => meter.readAsync(files), disk);
      await started.future;
      expect(meter.reading, isTrue);

      // Fire 5 overlapping ticks while first is in flight: all drop immediately with zero disk calls.
      for (var i = 0; i < 5; i++) {
        await IOOverrides.runWithIOOverrides(() => meter.readAsync(files), disk);
      }
      expect(disk.lengthCalls, 1);

      // Append another step while first is still blocked, then release first.
      appendStep(24000);
      gate.complete();
      await first;
      expect(meter.reading, isFalse);
      // Both steps are captured on catch-up.
      await IOOverrides.runWithIOOverrides(() => meter.readAsync(files), disk);
      expect(meter.levels['me'], hasLength(2));
      expect(meter.levels['me']![0], closeTo(12000 / 32768, 1e-6));
      expect(meter.levels['me']![1], closeTo(24000 / 32768, 1e-6));
      await meter.clearAsync();

      // Verify clearAsync while a read is in flight aborts cleanly, closes handles and leaves state empty.
      final gate2 = Completer<void>();
      final started2 = Completer<void>();
      final disk2 = _AsyncOnlyDisk(gate: gate2, onLengthStarted: () => started2.complete());
      final meter2 = RecordingMeter();
      addTearDown(meter2.dispose);
      final inFlight = IOOverrides.runWithIOOverrides(() => meter2.readAsync(files), disk2);
      await started2.future;
      final clearing = meter2.clearAsync();
      gate2.complete();
      await Future.wait([inFlight, clearing]);
      expect(meter2.levels, isEmpty);
      expect(meter2.now, isEmpty);
      expect(disk2.closeCalls, disk2.openCalls);
    });
  });
}
