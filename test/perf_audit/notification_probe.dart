// flutter test --no-pub -r expanded test/perf_audit/notification_probe.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/official_relays.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/standalone.dart';
import 'package:ghost_messaging/standalone/store.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/chat/thread.dart' show ThreadScreen;

import '../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../support/list_harness.dart';
import '../support/peers_of.dart';

void main() {
  testWidgets('one chat visible, events in another chat on the same network', (tester) async {
    ListPhone([]).install();
    final at = DateTime(2026, 12, 16);
    final network = FakeNetwork(
      'telegram',
      'Telegram',
      [
        for (final id in ['a', 'b']) InboxChat(network: 'telegram', id: id, title: 'Chat $id', date: at, snippet: ''),
      ],
      {
        'a': [
          for (var i = 0; i < 60; i++)
            InboxMessage(
              id: 'a-$i',
              text: 'Message $i in a, long enough for a line or two',
              date: at.add(Duration(minutes: i)),
              mine: i.isOdd,
            ),
        ],
      },
    );
    await pumpScreen(tester, await loadSheet(tester), InboxChatScreen(network: network, chatId: 'a'), AppState());
    await settle(tester);

    Future<void> measure(String? id) async {
      var newWidgets = 0, rebuilt = 0;
      final before = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (element, first) {
        if (first) {
          newWidgets++;
        } else {
          rebuilt++;
        }
      };
      try {
        for (var i = 0; i < 10; i++) {
          if (id != null) await network.send(id, 'Event $i in $id');
          await settle(tester);
        }
      } finally {
        debugOnRebuildDirtyWidget = before;
      }
      if (id == 'b') expect(newWidgets + rebuilt, 0);
      stdout.writeln('chat=${id ?? "idle"} builds per event: new=${newWidgets / 10} rebuilt=${rebuilt / 10}');
    }

    await measure(null);
    await measure('b');
    expect(network.messagesOf('a'), hasLength(60));
    await measure('a');
    expect(network.messagesOf('a'), hasLength(70));
  });

  test('one slow status response and two refresh callers', () async {
    final gate = Completer<void>();
    var asked = 0, answered = 0, notices = 0;
    Future<({int ms, Map<String, Object?>? mesh})?> ask(OfficialRelay r) async {
      asked++;
      if (r == officialRelays.last) await gate.future;
      answered++;
      return (ms: 20, mesh: null);
    }

    final status = OfficialRelays(ask: ask);
    addTearDown(status.dispose);
    status.addListener(() => notices++);
    var secondDone = false;
    final second = status.refresh().then((_) => secondDone = true);
    await Future<void>.delayed(Duration.zero);
    stdout.writeln(
      'before slow response: $answered/$asked answered, notices=$notices, secondDone=$secondDone, results=${status.asked}',
    );
    expect(asked, officialRelays.length);
    expect(status.asked, isTrue);
    expect(notices, greaterThan(0));
    expect(secondDone, isFalse);
    expect(officialRelays.where((r) => status.statusOf(r)?.up ?? false), hasLength(asked - 1));
    gate.complete();
    await second;
    await Future<void>.delayed(Duration.zero);
    stdout.writeln('after slow response: $answered/$asked answered, notices=$notices, results=${status.asked}');
    expect(status.asked, isTrue);
  });

  testWidgets('message reads while the phone is busy', (tester) async {
    ListPhone([]).install();
    final limits = <int>[];
    final gate = Completer<void>();
    var busy = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async {
        if (call.method == 'messages') {
          limits.add((call.arguments as Map)['limit'] as int);
          if (busy) await gate.future;
          return [
            for (var i = 0; i < 60; i++)
              {
                'id': i,
                'kind': 'sms',
                'address': '+15551230001',
                'body': 'Message $i',
                'date': 1797451200000 - i * 60000,
                'outgoing': i.isOdd,
                'state': 'sent',
                'read': true,
              },
          ];
        }
        if (call.method == 'prefs') return <String, String>{};
        if (call.method == 'e2e') return {'address': '+15551230001', 'state': 'none'};
        return null;
      },
    );
    await pumpScreen(
      tester,
      await loadSheet(tester),
      const ThreadScreen(thread: 1, people: [Person(address: '+15551230001')]),
      AppState(),
    );
    limits.clear();
    busy = true;
    for (var i = 0; i < 10; i++) {
      Sms.instance.changes.add(1);
    }
    await tester.pump();
    stdout.writeln('10 thread notifications, outstanding reads=${limits.length}, limits=$limits');
    expect(limits, [120]);
    gate.complete();
    await settle(tester);
    expect(limits, [120, 120]);
    stdout.writeln('reads after settling=${limits.length}');
  });

  test('standalone friend lookup and peer list setup', () async {
    final me = NetKeys.generate();
    final friends = [for (var i = 0; i < 200; i++) NetKeys.generate()];
    for (final size in [10, 50, 100, 200]) {
      final people = [
        for (var i = 0; i < size; i++) Buddy(username: 'friend$i', id: friends[i].id, key: base64Encode(friends[i].public)),
      ];
      final calls = StandaloneCalls.on(_CountingStore());
      await calls.invokeMethod<void>('buddiesKeep', {'json': jsonEncode(people)});
      await calls.flushed();
      final address = '@${people.last.username}';
      Future<Map?> lookup() => calls.invokeMethod<Map>('e2e', {'address': address});
      expect((await lookup())?['id'], people.last.id);
      final samples = <int>[];
      for (var i = 0; i < 7; i++) {
        final clock = Stopwatch()..start();
        final result = await lookup();
        samples.add(clock.elapsedMicroseconds);
        expect(result?['id'], people.last.id);
      }
      samples.sort();
      final setup = <int>[];
      final reference = peersOf(people, me);
      for (var i = 0; i < 3; i++) {
        final clock = Stopwatch()..start();
        final peers = await calls.chats.friends.peers(me);
        setup.add(clock.elapsedMicroseconds);
        expect(peers, hasLength(size));
        expect(peers, reference);
      }
      final cold = setup.first;
      setup.sort();
      stdout.writeln('friends=$size median one lookup us=${samples[3]} cold worker us=$cold median cached peers us=${setup[1]}');
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('standalone writes for small preference changes', () async {
    for (final size in [100, 1000, 10000]) {
      final store = _CountingStore();
      final calls = StandaloneCalls.on(store);
      final old = {
        'threads': [
          {
            'id': 1,
            'a': '@anna',
            'rows': [
              for (var i = 0; i < size; i++) {'i': i, 'b': 'x' * 80, 't': 1797451200000 + i, 'o': true, 's': 'sent'},
            ],
          },
        ],
      };
      await calls.chats.open(record: utf8.encode(jsonEncode(old)));
      addTearDown(calls.chats.close);
      expect(await calls.chats.messages(1, 0), hasLength(size));
      Future<void> put(int i) => calls.invokeMethod<void>('setPref', {'key': 'example', 'value': '$i'});
      await put(-1);
      await calls.flushed();
      store.lengths.clear();
      store.lastState = null;
      final micros = <int>[];
      for (var i = 0; i < 10; i++) {
        final clock = Stopwatch()..start();
        final done = put(i);
        micros.add(clock.elapsedMicroseconds);
        await done;
      }
      await calls.flushed();
      expect(store.lengths, hasLength(1));
      expect(jsonDecode(store.lastState!), {'prefs': containsPair('example', '9'), 'buddies': '[]', 'history': 1}, reason: 'the conversations are not written with it');
      micros.sort();
      stdout.writeln(
        'rows=$size median synchronous us=${(micros[4] + micros[5]) / 2} writes=${store.lengths.length} total chars=${store.lengths.fold<int>(0, (a, b) => a + b)}',
      );
    }
  });
}

class _CountingStore implements StandaloneStore {
  String? lastState;
  final lengths = <int>[];
  @override
  Future<void> writeState(String text) async {
    lengths.add(text.length);
    lastState = text;
  }
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
