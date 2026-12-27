// A computer writes summaries and shares them with the same account's phone (lib/ai/summary_sync.dart).
// Covers how long the phone waits, what it falls back to, and answers that are old, too large or malformed.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ai/summary_sync.dart';
import 'package:ghost_messaging/ai/qwen.dart';
import 'package:ghost_messaging/ai/summary_language.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/app/app_seen.dart';
import 'package:ghost_messaging/topics/chat_topics.dart';
import 'package:ghost_messaging/ai/local_ai.dart';
import 'package:uplink_routes/carrier.dart';
import 'package:uplink_crypto/packet.dart';
import 'package:ghost_messaging/net/switchboard.dart';
import 'package:ghost_messaging/perf/profile.dart';
import 'package:ghost_messaging/perf/app_usage.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ai/summaries.dart';
import 'package:ghost_messaging/tldr/dashboard.dart';
import 'package:ghost_messaging/ui/chat/chat_rail.dart';

import 'summary_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const lines = 'Maya: Can we meet?\nYou: Yes\nMaya: How about 5?\nYou: See you then';
  const text = 'Meeting at 5.';
  const map = SummaryKind.chatMap;
  late AppState desk, mobile;
  late SummarySync sender, phone;
  late List<Envelope> packets;
  late bool online;
  late String owner;
  Received from(Envelope packet, {String id = 'account', bool sealed = true}) => Received(Peer(id: id), packet, 'own-live', sealed: sealed);

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (
      call,
    ) async {
      if (call.method == 'messages') {
        return [
          for (final (i, words) in ['Bring the cable', 'Movie at 7?'].indexed)
            {'id': 2 - i, 'kind': 'sms', 'address': '123', 'body': words, 'date': 2000 - i * 1000, 'outgoing': false},
        ];
      }
      return null;
    });
    packets = [];
    online = true;
    owner = 'account';
    desk = AppState();
    mobile = AppState();
    sender = SummarySync(
      desktop: true,
      account: () => owner,
      send: (p) async {
        if (online) packets.add(p);
        return online;
      },
    )..start(desk);
    phone = SummarySync(desktop: false, account: () => owner, send: (_) async => fail('phone must never push back'))..start(mobile);
  });

  tearDown(() {
    phone.dispose();
    sender.dispose();
    SummarySync.debugInstance = null;
    LocalAi.debugCalls = null;
    LocalAi.instance.debugReset();
  });

  test('a phone ignores a synced chat map in another output language', () async {
    desk.setFlag(SummarySync.sendKey, true);
    SummaryLanguage.bind(desk);
    desk.set(SummaryLanguage.key, 'fr');
    sender.publish(map, lines, text);
    await sender.flush();
    SummaryLanguage.bind(mobile);
    phone.heard(from(packets.single));
    await phone.settled;
    expect(phone.lookup(map, lines), isNull);
    mobile.set(SummaryLanguage.key, 'en');
    expect(phone.lookup(map, lines), isNull);
    mobile.set(SummaryLanguage.key, 'fr');
    await phone.settled;
    expect(phone.lookup(map, lines), text);
    mobile.set(SummaryLanguage.key, SummaryLanguage.original);
  });

  test('only supported desktops run downloaded models', () {
    for (final os in ['android', 'ios', 'macos', 'web']) {
      expect(Qwen.supportsInference(os), isFalse);
    }
    for (final os in ['linux', 'windows']) {
      expect(Qwen.supportsInference(os), isTrue);
    }
  });

  void startWithWidgetClock() {
    phone.stop();
    phone.start(mobile);
    SummarySync.debugInstance = phone;
  }

  testWidgets('a matching desktop result wins during the grace period and stays out of the local cache', (tester) async {
    startWithWidgetClock();
    desk.setFlag(SummarySync.sendKey, true);
    final calls = <String>[];
    LocalAi.debugCalls = (method, args) async {
      calls.add(method);
      return 'Phone result.';
    };
    final pending = LocalAi.instance.summarize(lines, kind: SummaryKind.tldr, task: ProfileTask.dashboard);
    await phone.settled;
    await tester.pump(const Duration(seconds: 2));
    expect(calls, isEmpty);
    sender.publish(SummaryKind.tldr, lines, text);
    await sender.flush();
    phone.heard(from(packets.single));
    await phone.settled;
    await tester.pump();
    expect(await pending, text);
    expect(calls, isEmpty);
    mobile.setFlag(SummarySync.receiveKey, false);
    await phone.settled;
    expect(await LocalAi.instance.summarize(lines, kind: SummaryKind.tldr, task: ProfileTask.dashboard), 'Phone result.');
    expect(calls, ['summarize']);
  });

  testWidgets('one bounded wait for a burst, immediate manual work, no stale generation', (tester) async {
    startWithWidgetClock();
    final calls = <String>[];
    LocalAi.debugCalls = (method, args) async {
      calls.add(args['text'] as String);
      return 'Phone result.';
    };
    final ai = LocalAi.instance;
    var wanted = true;
    final pending = ai.summarize(lines, task: ProfileTask.unread);
    await phone.settled;
    await tester.pump(const Duration(seconds: 2));
    final stale = ai.summarize('$lines cancelled', kind: map, task: ProfileTask.prefetch, wanted: () => wanted);
    final joined = ai.summarize('$lines map', kind: map, task: ProfileTask.map);
    final weekly = ai.summarize('$lines week', kind: SummaryKind.tldr, task: ProfileTask.week);
    wanted = false;
    expect(await ai.summarize('Manual'), 'Phone result.');
    await tester.pump(SummarySync.desktopGrace - const Duration(seconds: 2, milliseconds: 1));
    expect(calls, ['Manual']);
    await tester.pump(const Duration(milliseconds: 1));
    expect(await pending, 'Phone result.');
    expect(await joined, 'Phone result.');
    expect(await weekly, 'Phone result.');
    expect(await stale, isNull);
    expect(await ai.summarize('Next', task: ProfileTask.unread), 'Phone result.');
    // The core gives a map already being read priority over background unread and weekly work.
    expect(calls, ['Manual', '$lines map', lines, '$lines week', 'Next']);
    await tester.pump(const Duration(seconds: 31));
    final later = ai.summarize('Later', task: ProfileTask.unread);
    await tester.pump(const Duration(seconds: 1));
    expect(calls, isNot(contains('Later')));
    mobile.setFlag(SummarySync.receiveKey, false);
    await phone.settled;
    await tester.pump();
    expect(await later, 'Phone result.');
  });

  testWidgets('a miss falls back through the Android system channel and the profile distinguishes the two stages', (tester) async {
    startWithWidgetClock();
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      calls.add(call.method);
      return call.method == 'summarize' ? 'Built-in recap.' : null;
    });
    AppSeen.set(true);
    final usage = AppUsage()..start();
    try {
      usage.record(benchmark: false, refreshHz: 60, screen: () => 'home');
      final answer = LocalAi.instance.summarize(lines, kind: SummaryKind.tldr, task: ProfileTask.dashboard);
      await phone.settled;
      await tester.pump(SummarySync.desktopGrace);
      expect(await answer, 'Built-in recap.');
      expect(calls, ['summarize']);
      usage.finishProfile();
      final report = usage.profile!.report('test').text;
      final work = jsonDecode(report)['work_count_totalMs_maxMs_empty'];
      expect(work['desktopWait'][3], 1);
      expect(work['systemSummary'][0], 1);
      expect(work['load'], isNull);
      expect(report, isNot(contains('Maya')));
    } finally {
      usage.stop();
    }
  });

  test('a phone can use a matching 27B summary without installing 27B', () async {
    final q = Qwen.instance;
    addTearDown(q.debugReset);
    q.debugReset(state: QwenState.ready, model: QwenModel.qwen35TwentySeven);
    desk.setFlag(SummarySync.sendKey, true);
    sender.publish(SummaryKind.tldr, lines, text);
    await sender.flush();
    expect(jsonEncode(packets.single.body), contains('qwen35TwentySeven'));
    q.debugReset(state: QwenState.ready, model: QwenModel.qwen35Four);
    phone.heard(from(packets.single));
    await phone.settled;
    expect(phone.lookup(SummaryKind.tldr, lines), text);
    expect(phone.lookup(SummaryKind.tldr, '$lines edited'), isNull);
  });

  test('a released desktop outbox survives an offline upgrade and keeps the offer time', () async {
    sender.dispose();
    final storage = await summaryStorage();
    final at = DateTime.now().millisecondsSinceEpoch - 120000;
    final row = ['tldr', 'ba' * 32, 'Meet at five.', 'system', at];
    desk.setFlag(SummarySync.sendKey, true);
    desk.keep('summary_outbox_account', jsonEncode({'rows': [row]}));
    desk.keep('summary_outbox_other', 'other account');
    online = false;
    sender = SummarySync(desktop: true, account: () => owner, host: storage, send: (packet) async {
      if (online) packets.add(packet);
      return online;
    })..start(desk);
    await sender.flush();
    expect(packets, isEmpty);
    expect(desk.choice('summary_outbox_account', ''), isEmpty);
    expect(desk.choice('summary_outbox_other', ''), 'other account');
    sender.stop();
    online = true;
    sender.start(desk);
    await sender.flush();
    expect(packets.single.body, {'v': 1, 'rows': [row]});
    sender.stop();
    sender.start(desk);
    await sender.flush();
    expect(packets, hasLength(1));
  });

  test('a thrown send keeps the same batch available for a retry', () async {
    sender.dispose();
    var attempts = 0;
    sender = SummarySync(desktop: true, account: () => owner, send: (packet) {
      packets.add(packet);
      if (++attempts == 1) throw StateError('disconnected');
      if (attempts == 2) return Future<bool>.error(StateError('offline'));
      return Future.value(true);
    })..start(desk);
    desk.setFlag(SummarySync.sendKey, true);
    sender.publish(map, lines, text);
    for (var i = 0; i < 4; ++i) {
      await sender.flush();
    }
    expect(packets, hasLength(3));
    expect(packets[1].body, packets.first.body);
    expect(packets.last.body, packets.first.body);
  });

  test('a queued map section stays off after map sharing is turned off and back on', () async {
    desk.setFlag(SummarySync.sendKey, true);
    sender.publish(map, lines, text);
    await sender.settled;
    desk.setFlag('chat_map_summaries', false);
    await sender.settled;
    desk.setFlag('chat_map_summaries', true);
    await sender.flush();
    expect(packets, isEmpty);
  });

  test('opt-in, retries across restart, deduplication, account checks and receiver controls', () async {
    // Use separate, persisted cores for the simulated desktop and phone.
    sender.dispose();
    phone.dispose();
    sender = SummarySync(desktop: true, account: () => owner, host: await summaryStorage(), send: (p) async {
      if (online) packets.add(p);
      return online;
    })..start(desk);
    phone = SummarySync(desktop: false, account: () => owner, host: await summaryStorage(),
        send: (_) async => fail('phone must never push back'))..start(mobile);
    sender.publish(map, lines, text);
    await sender.flush();
    expect(packets, isEmpty);
    desk.setFlag(SummarySync.sendKey, true);
    online = false;
    sender.publish(map, lines, text);
    sender.publish(SummaryKind.message, 'private', 'Manual result');
    await sender.flush();
    expect(packets, isEmpty);
    sender.stop();
    online = true;
    sender.start(desk);
    await sender.flush();
    expect(packets, hasLength(1), reason: 'the unsent batch resumes on reopening');
    sender.stop();
    sender.start(desk);
    sender.publish(map, lines, text);
    await sender.flush();
    final packet = packets.single;
    expect(packet.body['rows'], hasLength(1));
    expect(jsonEncode(packet.body), isNot(contains('See you then')));
    phone.heard(from(packet, sealed: false));
    await phone.settled;
    phone.heard(from(packet, id: 'other'));
    await phone.settled;
    expect(phone.lookup(map, lines), isNull);
    phone.heard(from(packet));
    await phone.settled;
    phone.stop();
    phone.start(mobile);
    await phone.settled;
    expect(phone.lookup(map, lines), text);
    expect(phone.lookup(SummaryKind.tldr, lines), isNull);
    expect(phone.lookup(map, lines.replaceFirst('Maya', 'Lee')), isNull);
    owner = 'another';
    expect(phone.lookup(map, lines), isNull);
    owner = 'account';
    mobile.setFlag('chat_map_summaries', false);
    phone.heard(from(packet));
    await phone.settled;
    expect(phone.lookup(map, lines), isNull);
    mobile.setFlag('chat_map_summaries', true);
    await phone.settled;
    expect(phone.lookup(map, lines), isNull);
    mobile.setFlag(SummarySync.receiveKey, false);
    await phone.settled;
    phone.heard(from(packet));
    await phone.settled;
    expect(phone.hasReceived, isFalse);
    sender.publish(map, 'another', 'pending');
    desk.setFlag(SummarySync.sendKey, false);
    await sender.flush();
    expect(packets, hasLength(1));
  });

  test('oversized, malformed, old and out-of-order answers cannot replace a newer one', () async {
    desk.setFlag(SummarySync.sendKey, true);
    sender.publish(map, lines, text);
    await sender.flush();
    final packet = packets.single;
    final fields = (packet.body['rows'] as List).single as List;
    void spoof(List row, {int count = 1}) {
      phone.heard(from(Envelope(kind: packet.kind, body: {'v': 1, 'rows': List.filled(count, row)})));
    }

    spoof([null, [], false]);
    spoof(fields, count: 40);
    spoof([...fields.take(4), 0]);
    spoof([...fields.take(2), 'x' * 601, ...fields.skip(3)]);
    await phone.settled;
    expect(phone.hasReceived, isFalse);
    phone.heard(from(packet));
    await phone.settled;
    spoof([...fields.take(2), 'older', fields[3], (fields.last as int) - 5000]);
    await phone.settled;
    expect(phone.lookup(map, lines), text);
    mobile.setFlag('summaries', false);
    await phone.settled;
    expect(phone.lookup(map, lines), isNull);
  });

  test('a model-free phone uses the matching map, unread and TL;DR summaries and keeps edits safe', () async {
    SummarySync.debugInstance = phone;
    LocalAi.debugCalls = (method, args) async {
      expect(method, 'status');
      return 'unavailable';
    };
    final summaries = Summaries.instance;
    await summaries.start(mobile);
    expect(ChatTopics.on, isFalse);
    desk.setFlag(SummarySync.sendKey, true);
    const unread = 'Maya: Movie at 7?\nMaya: Bring the cable';
    sender.publish(map, lines, text);
    sender.publish(SummaryKind.tldr, unread, 'Plans for a movie.');
    sender.publish(SummaryKind.conversation, unread, 'Bring the cable at 7.');
    await sender.flush();
    phone.heard(from(packets.single));
    await phone.settled;
    final marks = [
      for (final (i, line) in lines.split('\n').indexed)
        RailMark(
          id: 'phone-$i',
          at: 1000 + i,
          who: line.split(': ').first,
          name: line.split(': ').first,
          mine: line.startsWith('You:'),
          text: SummaryKind.bodyOf(line),
        ),
    ].reversed.toList();
    final topics = ChatTopics.instance;
    expect(ChatTopics.on, isTrue);
    topics.ask('phone', marks, app: mobile);
    expect(topics.topicsFor('phone', marks).single.label, text);
    final edited = [const RailMark(id: 'phone-3', at: 1003, who: 'You', mine: true, text: 'Cancelled'), ...marks.skip(1)];
    topics.ask('phone', edited, app: mobile);
    expect(topics.topicsFor('phone', edited), isEmpty);
    expect(mobile.withPrefix('map_summaries_'), isEmpty);
    final c = Conversation.from({
      'id': 95,
      'date': 2000,
      'people': [
        {'address': '123', 'name': 'Maya'},
      ],
      'snippet': 'Bring the cable',
      'unread': true,
    });
    summaries.want(c);
    await pumpEventQueue();
    expect(summaries.of(c), 'Bring the cable at 7.');
    expect(mobile.choice('summary_95', ''), isEmpty);
    final day = TldrDay(app: mobile);
    final card = TldrCard(
      key: 'other-thread-id',
      title: 'Maya',
      kind: TldrKind.dm,
      count: 2,
      last: c.date,
      opens: c,
      lines: [for (final line in unread.split('\n')) (who: 'Maya', mine: false, text: SummaryKind.bodyOf(line), at: c.date)],
    );
    expect(day.summaryOf(card), 'Plans for a movie.');
    mobile.setFlag(SummarySync.receiveKey, false);
    await phone.settled;
    expect(day.summaryOf(card), isNull);
    expect(summaries.of(c), isNull);
    expect(ChatTopics.on, isFalse);
    day.dispose();
  });

  // Simulate a restart with a valid, saved local result. The desktop packet
  // is about an entirely different transcript, and only arrives in case 2.
  for (final seed in [false, true]) {
    testWidgets('cold cache, unrelated synced card present = $seed', (
      tester,
    ) async {
      startWithWidgetClock();
      if (seed) {
        desk.setFlag(SummarySync.sendKey, true);
        sender.publish(map, lines, text);
        await sender.flush();
        phone.heard(from(packets.single));
        await phone.settled;
      }
      expect(phone.hasReceived, seed);
      var nativeCalls = 0;
      LocalAi.debugCalls = (method, args) async {
        if (method == 'summarize') {
          nativeCalls++;
          return 'Regenerated result';
        }
        return 'available';
      };
      await Summaries.instance.start(mobile);
      expect(Summaries.instance.status, 'available');
      final c = Conversation.from({
        'id': 519,
        'date': 2000,
        'people': [
          {'address': '123', 'name': 'Maya'},
        ],
        'snippet': 'Bring the cable',
        'unread': true,
      });
      const unread = 'Maya: Movie at 7?\nMaya: Bring the cable';
      final key = SummarySync.key(SummaryKind.conversation, unread);
      phone.save(SummaryKind.conversation, key, 'Existing result');
      await phone.settled;
      expect(phone.cached(SummaryKind.conversation, key), 'Existing result');
      expect(mobile.choice('summary_519', ''), isEmpty);
      Summaries.instance.want(c);
      await tester.pump();
      await tester.pump(SummarySync.desktopGrace + const Duration(seconds: 1));
      await tester.pump();
      expect(nativeCalls, 0);
      expect(Summaries.instance.of(c), 'Existing result');
    });
  }
  testWidgets('temporary provider failure and a second unread request', (
    tester,
  ) async {
    startWithWidgetClock();
    mobile.setFlag(SummarySync.receiveKey, false);
    await phone.settled;
    int n = 0;
    LocalAi.debugCalls = (method, args) async {
      if (method == 'summarize') {
        n++;
        return n == 1 ? null : 'Recovered';
      }
      return 'available';
    };
    await Summaries.instance.start(mobile);
    final c = Conversation.from({
      'id': 521,
      'date': 2000,
      'people': [
        {'address': '123', 'name': 'Maya'},
      ],
      'snippet': 'Bring the cable',
      'unread': true,
    });
    Summaries.instance.want(c);
    await tester.pump();
    expect(n, 1);
    expect(Summaries.instance.of(c), isNull);
    expect(mobile.choice('summary_521', ''), isEmpty);
    Summaries.instance.want(c);
    await tester.pump();
    expect(n, 1, reason: 'a rebuild should not retry immediately');
    await tester.pump(const Duration(minutes: 5));
    Summaries.instance.want(c);
    await tester.pump();
    expect(n, 2);
    expect(Summaries.instance.of(c), 'Recovered');
    expect(mobile.choice('summary_521', ''), isEmpty);
    expect(phone.cached(SummaryKind.conversation, SummarySync.key(SummaryKind.conversation,
        'Maya: Movie at 7?\nMaya: Bring the cable')), 'Recovered');
  });
}
