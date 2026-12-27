// Weekly catch-up (lib/tldr/tldr_week.dart): which of the last seven days' messages are read, and how they are split up
// for the summary model. Slack and Discord history that could not be read in full is said to be incomplete.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/ai/local_ai.dart';
import 'package:ghost_messaging/ai/summary_sync.dart';

import '../ai/summary_storage.dart';
import 'package:ghost_messaging/tldr/dashboard.dart';

import '../inbox/human_check_test.dart' show GateNet;
import '../inbox/inbox_account_helper_test.dart' show FakeHelper, msg, settle;
import '../support/list_harness.dart' show ListPhone;

class _OpeningNetwork extends GateNet {
  _OpeningNetwork() : super('signal');
  final opened = Completer<void>();
  final feed = Completer<List<InboxMessage>>();

  @override
  Future<List<InboxMessage>> heldMessages(String chatId, {int? newest}) {
    if (!opened.isCompleted) opened.complete();
    return feed.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime(2026, 12, 19, 13);
  int ago(int minutes) => now.subtract(Duration(minutes: minutes)).millisecondsSinceEpoch;
  late Directory dir;
  late AppState app;
  late TldrWeek week;
  late ListPhone phone;
  final calls = <String>[];
  final helpers = <AccountHelper>[];
  setUp(() {
    dir = Directory.systemTemp.createTempSync('test-week-');
    app = AppState();
    week = TldrWeek(app, clock: () => now);
    phone = ListPhone([])..install();
    calls.clear();
    Inbox.instance = Inbox.of([]);
    LocalAi.instance.debugReset();
    LocalAi.debugCalls = (method, args) async {
      if (method == 'status') return 'available';
      expect(method, 'summarize');
      calls.add(args['text']! as String);
      return 'Recap ${calls.length}';
    };
  });
  tearDown(() async {
    week.dispose();
    for (final h in helpers) {
      h.dispose();
    }
    helpers.clear();
    LocalAi.debugCalls = null;
    LocalAi.instance.debugReset();
    Inbox.instance = null;
    await settle();
    dir.deleteSync(recursive: true);
  });

  test('all pages, exact rolling week, read and muted, only eligible messages, fresh rerun', () async {
    final sync = SummarySync(desktop: true, account: () => 'local', send: (_) async => false, host: await summaryStorage());
    SummarySync.debugInstance = sync;
    addTearDown(() {
      SummarySync.debugInstance = null;
      sync.dispose();
    });
    sync.start(app);
    await sync.settled;
    for (var i = 1; i <= 84; i++) {
      phone.conversations.add({
        'id': i,
        'people': [ListPhone.person('number$i', 'Person $i')],
        'date': ago(i),
        'muted': i == 4,
        'archived': i == 2,
        'blocked': i == 3,
        'snippet': '',
        'unread': false,
      });
      phone.messages[i] = [
        for (final j in i == 1 ? [-1, ...List.generate(41, (j) => j), 10080, 10081] : [i])
          {'id': j, 'date': ago(j), 'kind': 'sms', 'body': 'thread-$i line $j.', 'address': 'number$i', 'state': 'received', 'outgoing': false},
      ];
    }
    await week.scan();
    expect(week.gaps, isEmpty);
    expect(phone.lots, [0, 80]);
    expect(week.chats, hasLength(81));
    expect(week.chats.map((c) => c.card.key), unorderedEquals([for (var i = 1; i <= 84; i++) if (i == 1 || i > 4) 'text:$i']));
    for (final id in [2, 3, 4]) {
      expect(calls.join(), isNot(contains('thread-$id ')), reason: 'archived, blocked and muted chats stay closed');
    }
    final first = week.chats.first;
    expect(first.card.count, 42);
    expect(first.batches.map((b) => b.lines.length), [20, 20, 2]);
    expect(first.batches.first.input, contains('line 10080.'));
    expect(first.batches.last.input, contains('line 0.'));
    expect(calls.join(), isNot(contains('line 10081.')));
    expect(calls.join(), isNot(contains('line -1.')));
    expect(week.summarized, week.total);
    final n = calls.length;
    await sync.settled;
    LocalAi.instance.debugReset();
    await sync.settled;
    await week.scan();
    expect(calls, hasLength(n));
    await week.scan(refresh: true);
    expect(calls, hasLength(2 * n));
    expect(week.chats.first.batches.first.summary, 'Recap ${n + 1}');
    expect(phone.asked, isEmpty);
  });
  test('oversized messages are split on scalar boundaries with no duplicate count', () {
    final text = 'hi 🎶🌷 漢字 ' * 500;
    final batches = WeekBatch.split([(who: 'Jo', text: text, at: now, mine: false)]);
    expect(batches.length, greaterThan(5));
    expect(batches.map((b) => b.lines.single.text).join(), text);
    expect(batches.every((b) => b.first == 0 && b.last == 0 && utf8.encode(b.input).length <= WeekBatch.maxBytes), isTrue);
  });

  Future<(AccountHelper, FakeHelper)> network(HelperService service, Object? Function(Map<String, Object?>) answer) async {
    final fake = FakeHelper()..linked = true;
    fake.answer = (r) => switch (r['op']) {
      'workspaces' => [
        {'id': '100', 'name': 'Studio', 'me': 'me-1', 'connected': true},
      ],
      'chats' => [],
      _ => answer(r),
    };
    final helper = AccountHelper(service, link: () async => fake.lines, folder: dir.path);
    helper.listStore = app;
    helpers.add(helper);
    await helper.start(app);
    await settle();
    Inbox.instance = Inbox.of([helper]);
    return (helper, fake);
  }

  test('joined Slack groups, quiet DMs, older parents, duplicate replies and full page cursors', () async {
    final (h, f) = await network(slackService, (r) {
      final chat = (r['chat'] ?? r['to'] ?? '') as String;
      switch (r['op']) {
        case 'recap_chats':
          if (r['cursor'] == '2') {
            return {
              'chats': [
                {'id': '100-D', 'title': 'Ada', 'group': false},
              ],
            };
          }
          return {
            'chats': [
              {'id': '100-C', 'title': '#test', 'group': true},
              {'id': '100-X', 'title': 'Left', 'member': false},
              {'id': '100-B', 'title': 'Blocked'},
            ],
            'next': '2',
          };
        case 'recap_roots':
          return {
            'roots': {
              '100-C': ['oldParent'],
              '100-X': ['other'],
            },
          };
        case 'history':
          if (chat == '100-D') {
            return {
              'messages': [msg(chat, '1', 'DM', ts: ago(20))],
            };
          }
          if (r['before'] == 'mid') {
            return {
              'messages': [msg(chat, '2', 'Older', ts: ago(500)), msg(chat, '3', 'Outside', ts: ago(12000))],
            };
          }
          return {
            'messages': [msg(chat, 'mid', 'Channel', ts: ago(15)), msg(chat, '4', 'Hidden', ts: ago(5), from: 'bad')],
            'more': true,
            'before': 'mid',
          };
        case 'thread':
          expect(r['target'], 'oldParent');
          return {
            'messages': [
              ...[
                msg(chat, '5', 'First reply', ts: ago(60)),
                if (r['cursor'] == 'resume') msg(chat, '6', 'Second reply', ts: ago(45)),
              ].map((m) => {...m, 'thread': 'oldParent'}),
            ],
            if (r['cursor'] == null) 'next': 'resume',
          };
      }
      return null;
    });
    h.setLocal('blocked', '100-B', true);
    h.setLocal('blocked', 'bad', true);
    await week.scan();
    expect(week.gaps, isEmpty);
    expect(week.chats.map((c) => c.card.key), unorderedEquals(['net:slack:100-C', 'net:slack:100-D', 'net:slack:100-C:thread:oldParent']));
    expect(week.total, 5);
    expect(week.chats.every((c) => c.location == 'Studio'), isTrue);
    expect(calls.join(), isNot(contains('Hidden')));
    expect(calls.join(), isNot(contains('Outside')));
    expect(f.ops, isNot(contains('read')));
    expect(f.ops, isNot(contains('thread_read')));
    expect(h.messagesOf('100-C'), isEmpty);
  });
  test('Discord server channels, threads, groups and incomplete history remain visible separately', () async {
    final (discord, f) = await network(discordService, (r) {
      final chat = r['chat'] as String? ?? '';
      return switch (r['op']) {
        'recap_chats' => {
          'chats': [
            {'id': '12', 'title': 'A and B', 'group': true},
            {'id': '13', 'title': 'DM'},
          ],
        },
        'channels' => [
          {'id': 'guild:100:1', 'name': 'art', 'member': true},
          {'id': 'guild:100:2', 'name': 'sketch', 'thread': true, 'parent_name': 'art', 'member': true},
        ],
        'history' when chat == '13' => throw StateError('offline'),
        'history' => {
          'messages': [msg(chat, '1', 'Hello from $chat', ts: ago(50))],
        },
        _ => null,
      };
    });
    await week.scan();
    expect(week.total, 3);
    expect(week.gaps.single, contains('DM'));
    expect(week.chats.map((c) => c.location), contains('Studio / #art'));
    expect(f.asked.where((r) => r['op'] == 'history').every((r) => r['quiet'] == true), isTrue);
    discord.setSynced('100', false);
    expect(week.chats, isEmpty);
    expect(f.ops, isNot(contains('read')));
  });

  test('stopping while a local feed opens prevents a later network history request', () async {
    var loads = 0;
    final network = _OpeningNetwork()
      ..listStore = app
      ..loading = () => loads++;
    addTearDown(network.dispose);
    network.set([InboxChat(network: network.id, id: 'chat', title: 'Friends', group: true, date: now)]);
    Inbox.instance = Inbox.of([network]);
    final run = week.scan();
    await network.opened.future.timeout(const Duration(seconds: 5));
    week.stop();
    network.feed.complete([]);
    await run;
    expect(loads, 0);
    expect(week.chats, isEmpty);
    expect(week.stopped, isTrue);
    expect(week.running, isFalse);
  });

  test('switching off summaries invalidates in-flight work', () async {
    final pending = Completer<String>();
    final started = Completer<void>();
    LocalAi.debugCalls = (method, args) async {
      if (method == 'status') return 'available';
      started.complete();
      return pending.future;
    };
    await network(
      discordService,
      (r) => switch (r['op']) {
        'recap_chats' => {
          'chats': [
            {'id': '123', 'title': 'Test'},
          ],
        },
        'channels' => [],
        'history' => {
          'messages': [msg('123', '1', 'Hello', ts: ago(2))],
        },
        _ => null,
      },
    );
    final run = week.scan();
    await started.future.timeout(const Duration(seconds: 5));
    app.setFlag('summaries', false);
    pending.complete('Stale response');
    await run;
    expect(week.chats, isEmpty);
    expect(week.running, isFalse);
  });
}
