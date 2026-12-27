import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/merged_chats.dart';
import 'package:ghost_messaging/inbox/workspaces.dart';
import 'package:ghost_messaging/sms.dart' show Message;

import 'inbox_account_helper_test.dart' show FakeHelper, settle;

class _Archive extends AccountHelper {
  _Archive() : super(discordService);

  @override
  InboxWorkspace discordThreadWorkspace(String parent, int epoch) => const InboxWorkspace(network: 'discord', id: '1', name: 'One', me: '7');
  @override
  WorkspaceChannel channelOf(String chatId) =>
      WorkspaceChannel(chatId: chatId, name: chatId, member: true, canStartThread: true, canStartPrivateThread: true, announce: chatId == 'news', archived: chatId == 'old');
  final requests = <Object?>[];

  @override
  Future<String> askLine(String op, String args) async {
    expect(op, 'archived_threads');
    requests.add(jsonDecode(args));
    return jsonEncode({
      'threads': [
        for (final (id, parent, hidden) in [('2', '3', false), ('12x', '3', false), ('4', '3', true), ('5', '6', false)])
          {'id': id, 'parent': parent, 'private': hidden, 'archived': true, 'kind': 'thread'},
      ],
      'next': '2',
    });
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('the archive belongs to one parent, page and visibility', () async {
    final n = _Archive();
    addTearDown(n.dispose);
    expect(
      [
        for (final id in ['one', 'news', 'old'])
          for (final private in [false, true]) n.canStartThread(id, private: private),
      ],
      [true, true, true, false, false, false],
    );
    final public = await n.archivedThreads('guild:1:3', epoch: 0);
    final hidden = await n.archivedThreads('guild:1:3', epoch: 0, private: true);
    expect((public.threads.single['id'], hidden.threads.single['id'], public.next), ('2', '4', '2'));
    await expectLater(n.archivedThreads('guild:1:3', epoch: 0, cursor: '2'), throwsStateError);
    const scope = {'team': '1', 'actor': '7', 'to': 'guild:1:3'};
    expect(n.requests, [
      {...scope, 'private': false},
      {...scope, 'private': true},
      {...scope, 'private': false, 'cursor': '2'},
    ]);
  });

  test('a roster keeps the last match, excludes bots and never becomes the address book', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => null);
    final dir = Directory.systemTemp.createTempSync('roster');
    addTearDown(() => dir.deleteSync(recursive: true));
    final h = FakeHelper()..linked = true;
    h.answer = (request) => switch (request['op']) {
      'contacts' => [
        {'id': 'a', 'name': 'Avery'},
        {'id': 'b', 'name': 'Ada'},
        {'id': 'a', 'name': '  Zara  ', 'handle': ' @A '},
        {'id': 'bot', 'name': 'Ana', 'bot': true},
        {'id': 'me-1', 'name': 'Amy'},
      ],
      _ => null,
    };
    final n = AccountHelper(discordService, link: () async => h.lines, folder: dir.path);
    addTearDown(n.dispose);
    await n.start(AppState());
    await settle();
    expect([for (final c in await n.findPeople('a')) (c.id, c.name, c.handle)], [('b', 'Ada', null), ('a', 'Zara', '@A')]);
    expect(n.contacts, isEmpty);
    expect(n.directory, isEmpty);
  });

  test('a recap skips other chats, stops at the cutoff and rejects repeated cursors', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => null);
    final dir = Directory.systemTemp.createTempSync('snapshot');
    addTearDown(() => dir.deleteSync(recursive: true));
    final h = FakeHelper()..linked = true;
    final n = AccountHelper(discordService, link: () async => h.lines, folder: dir.path);
    addTearDown(n.dispose);
    await n.start(AppState());
    await settle();
    final calls = <String?>[];
    var repeat = false;
    h.answer = (r) {
      if (r['op'] != 'history') return null;
      calls.add(r['before'] as String?);
      return {
        'messages': [
          {'id': 'a', 'ts': 5000, 'text': 'first'},
          {'id': 'b', 'chat': 'other', 'ts': 1000, 'text': 'wrong'},
          if (r['before'] == null || repeat) {'id': 'c', 'ts': 4000, 'text': 'second'} else {'id': 'd', 'ts': 3000, 'text': 'third'},
        ],
        'more': true,
      };
    };
    Future<List<String>> history() => n.recapHistory('chat', DateTime.fromMillisecondsSinceEpoch(4000), {}, () => true).map((m) => m.id).toList();
    expect(await history(), ['a', 'c', 'a']);
    expect(calls, [null, 'c']);
    repeat = true;
    await expectLater(history(), throwsA(isA<StateError>().having((it) => it.message, 'why', 'Repeated history page')));
    expect(n.holds('chat'), isFalse);
  });

  test('merged texts keep their source, message key and delivery state', () {
    MergedChats.reset();
    final one = MergedChats.instance;
    final messages = [
      for (final (address, kind, state) in [('text:@amy', 'sms', 'waiting'), ('text:123', 'rcs', 'failed'), ('text:456', 'net', 'read')])
        one.fromText(address, Message(id: 7, kind: kind, address: address, date: DateTime(2025), body: 'hi', state: state, outgoing: true)),
    ];
    expect([for (final m in messages) (m.id, m.via, m.state)], [('sms7', 'uplink', 'sending'), ('rcs7', 'sms', 'failed'), ('net7', 'uplink', 'sent')]);
    expect(MergedChats.split('discord:guild:1\u001ea\u001eb'), ('discord:guild:1', 'a\u001eb'));
  });
}
