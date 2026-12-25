// A loaded machine takes its time over 200 chats; a test cut short would go on counting under the ones after it.
@Timeout(Duration(minutes: 10))
library;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/human_check.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/kept_writer.dart';
import 'package:ghost_messaging/inbox/matrix.dart';
import 'package:ghost_messaging/inbox/signal.dart';
import 'package:ghost_messaging/inbox/telegram.dart';
import 'package:ghost_messaging/inbox/whatsapp.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';

import 'inbox_account_helper_test.dart' show FakeHelper, settle;
import 'inbox_matrix_test.dart' as mx;
import 'inbox_signal_test.dart' as sig;
import 'inbox_telegram_test.dart' show FakeTd;
import 'inbox_whatsapp_test.dart' as wa;
import '../support/list_harness.dart' show loadSheet, pumpScreen;

/// The sixth performance audit, batch "inbox4" (lib/inbox): what a receipt, a name, a face, a file and a send cost the
/// chats they don't change, how often the whole list of contacts is made, how often a phone is told as Telegram's first
/// chats come, and how much of the kept chats is read and written in one go on the isolate that draws. Each measurement
/// prints `PERF|<finding>|<what>|<number>|<unit>`; a count is held to [most].
void perf(String finding, String what, num number, String unit, {int? most}) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
  if (most != null) expect(number, lessThanOrEqualTo(most), reason: what);
}

typedef Json = Map<String, Object?>;

const _acme = {'id': 'T1', 'name': 'Acme', 'domain': 'acme', 'url': 'https://acme.slack.com/', 'me': 'U1', 'my_name': 'Matt', 'connected': true};
const _t0 = 1763200000000;

/// A message as an account helper's `message` event says it, and Signal's and WhatsApp's do.
Json _said(String chat, String id, String text, {String from = 'U9', String name = 'Nia', bool mine = false, bool group = false, int? ts, Object? quote, List<Object?> media = const []}) =>
    {'ev': 'message', 'chat': chat, 'group': group, 'id': id, 'from': from, 'name': name, 'mine': mine, 'ts': ts ?? _t0, 'text': text, 'media': media, 'quote': ?quote};

/// A picture, by the pointer each of the networks brings it down with.
List<Object?> _picture(String key) => [
  {'pointer': {'url': key, 'key': key, 'kind': 'image'}, 'mxc': 'mxc://s/$key', 'mime': 'image/png', 'name': '$key.png'},
];

/// [service] signed in through a stand-in for its helper, with nothing in it yet.
Future<(AccountHelper, FakeHelper)> _account(Directory dir, HelperService service, {Object? Function(Json r)? answer}) async {
  final helper = FakeHelper()..linked = true;
  if (answer != null) helper.answer = answer;
  final n = AccountHelper(service, link: () async => helper, folder: dir.path);
  await n.start(AppState());
  await settle();
  return (n, helper);
}

/// Slack signed in to one workspace with [chats] direct messages, each holding [held] messages of this account's own;
/// [members]: each says who it is with.
Future<(AccountHelper, FakeHelper)> _slack(Directory dir, {int chats = 200, int held = 50, bool members = false, Object? Function(Json r)? answer}) async {
  final (n, helper) = await _account(dir, slackService, answer: (r) => switch (r['op']) {
        'workspaces' => [_acme],
        'chats' => [
            for (var c = 0; c < chats; c++)
              {'id': 'T1-D$c', 'title': 'Person $c', 'group': false, 'team': 'T1', 'kind': 'dm', 'unread': 0, 'last': _t0 + c * 1000, if (members) 'members': [{'id': 'U$c-p', 'name': 'Person $c'}]},
          ],
        _ => answer?.call(r),
      });
  for (var c = 0; c < chats; c++) {
    for (var m = 0; m < held; m++) {
      helper.event(_said('T1-D$c', '${1763200000 + c}.${m.toString().padLeft(6, '0')}', 'Message $m of chat $c, with a few more words to make it a line.', from: 'U1', name: 'Matt', mine: true, ts: _t0 + c * 1000 + m));
    }
  }
  await settle();
  return (n, helper);
}

Future<(Signal, sig.FakeHelper)> _signal(Directory dir, {Object? Function(Json r)? answer}) async {
  final helper = sig.FakeHelper()..linked = true;
  if (answer != null) helper.answer = answer;
  final n = Signal(link: () async => helper, folder: '${dir.path}/signal');
  await n.start(AppState());
  return (n, helper);
}

Future<(WhatsApp, wa.FakeHelper)> _whatsapp(Directory dir, {Object? Function(Json r)? answer}) async {
  final helper = wa.FakeHelper()..linked = true;
  if (answer != null) helper.answer = answer;
  final n = WhatsApp(link: () async => helper, folder: '${dir.path}/whatsapp');
  await n.start(AppState());
  return (n, helper);
}

Future<(Matrix, mx.FakeHelper)> _matrix(Directory dir, {int rooms = 1, Object? Function(Json r)? answer}) async {
  final helper = mx.FakeHelper()
    ..status = mx.signedIn
    ..answer = (r) => r['op'] == 'rooms' ? [for (var c = 0; c < rooms; c++) {...mx.dm(), 'id': '!r$c:s'}] : answer?.call(r);
  final n = Matrix(link: () async => helper, folder: '${dir.path}/matrix');
  await n.start(AppState());
  return (n, helper);
}

/// Signal, WhatsApp and Matrix signed in, each with [_chats] chats of 50 messages from the other person, a clock's second
/// apart: the network, how its helper says something, and the chats' ids. [answer] answers all three.
typedef _Filled = ({InboxNetwork n, void Function(Json) say, List<String> chats});
const _chats = 20;
Future<List<_Filled>> _three(Directory dir, {Object? Function(Json r)? answer}) async {
  final (signal, s) = await _signal(dir, answer: answer);
  final (whatsapp, w) = await _whatsapp(dir, answer: answer);
  final (matrix, x) = await _matrix(dir, rooms: _chats, answer: answer);
  for (final n in <InboxNetwork>[signal, whatsapp, matrix]) {
    addTearDown(n.dispose);
  }
  await settle();
  final all = <_Filled>[
    (n: signal, say: s.event, chats: [for (var c = 0; c < _chats; c++) 'aci-$c']),
    (n: whatsapp, say: w.event, chats: [for (var c = 0; c < _chats; c++) '1555010$c@s.whatsapp.net']),
    (n: matrix, say: x.event, chats: [for (var c = 0; c < _chats; c++) '!r$c:s']),
  ];
  for (final (:n, :say, :chats) in all) {
    for (final (c, chat) in chats.indexed) {
      for (var m = 0; m < 50; m++) {
        final ts = _t0 + c * 100000 + m * 1000;
        say(n.id == 'matrix' ? mx.msg(chat, '\$$c-$m', from: '@p$c:s', name: 'Person $c', text: 'Message $m', ts: ts) : _said(chat, 'M$c-$m', 'Message $m', from: chat, name: 'Person $c', ts: ts));
      }
    }
    await settle();
    expect(n.chats, hasLength(_chats));
  }
  return all;
}

/// How many of the things handed out were made for it: each one once, however often it is handed out.
class _Made<T extends Object> {
  final _seen = HashSet<T>.identity();
  void take(Iterable<T> given) => _seen.addAll(given);
  int get count => _seen.length;
}

/// How often [n] tells its listeners, and how often the open page of [chat] is told ([InboxNetwork.changesFor]).
class _Heard {
  _Heard(InboxNetwork n, String chat) {
    n.addListener(() => all++);
    n.changesFor(chat).addListener(() => page++);
  }
  int all = 0, page = 0;
}

/// What the app reads of [n] again after a telling: the list, the open chat, and the twenty newest (Messages, the map).
void _read(InboxNetwork n, String open) {
  for (final chat in [open, for (final c in n.shownChats.take(20)) c.id]) {
    n.shownMessages(chat);
  }
}

// --- Telegram's words, with the fields that are read ------------------------------------------------------------------

/// A minute of 2026-12-21, in seconds as Telegram dates things.
const _tg0 = 1766300000;

Json _tgUser(int id, {bool contact = false, bool bot = false, int? photo}) => {
      '@type': 'user', 'id': id, 'first_name': 'Person', 'last_name': '$id', 'is_contact': contact, 'type': {'@type': bot ? 'userTypeBot' : 'userTypeRegular'},
      if (photo != null)
        'profile_photo': {
          '@type': 'profilePhoto',
          'small': {'@type': 'file', 'id': photo, 'local': {'@type': 'localFile', 'path': '', 'is_downloading_completed': false}},
        },
    };

Json _tgMessage(int id, int chat, {int? from, required int at, String text = 'hello'}) => {
      '@type': 'message', 'id': id, 'chat_id': chat, 'date': _tg0 + at, 'is_outgoing': false,
      'sender_id': from == null ? {'@type': 'messageSenderChat', 'chat_id': chat} : {'@type': 'messageSenderUser', 'user_id': from},
      'content': {'@type': 'messageText', 'text': {'@type': 'formattedText', 'text': text, 'entities': <Object?>[]}},
    };

Json _tgPlace(int at) => {'@type': 'chatPosition', 'list': {'@type': 'chatListMain'}, 'order': '${_tg0 * 4 + at}', 'is_pinned': false};

/// A chat as it comes: a person's where [id] is above zero, a channel where [channel], else a group.
Json _tgChat(int id, {bool channel = false}) => {
      '@type': 'updateNewChat',
      'chat': {
        '@type': 'chat', 'id': id, 'title': 'Chat $id', 'positions': <Object?>[], 'unread_count': 0,
        'type': id > 0 ? {'@type': 'chatTypePrivate', 'user_id': id} : {'@type': 'chatTypeSupergroup', 'supergroup_id': id.abs(), 'is_channel': channel},
      },
    };

Json _tgLast(int id, {int? from, required int at, int message = 1}) =>
    {'@type': 'updateChatLastMessage', 'chat_id': id, 'last_message': _tgMessage(message, id, from: from, at: at), 'positions': [_tgPlace(at)]};

/// One message come in, as TDLib tells of it: the message, the chat's last message with its place, and its count.
List<Json> _tgIncoming(int chat, int id, {required int at, int unread = 1}) => [
      {'@type': 'updateNewMessage', 'message': _tgMessage(id, chat, from: chat, at: at)},
      _tgLast(chat, from: chat, at: at, message: id),
      {'@type': 'updateChatReadInbox', 'chat_id': chat, 'last_read_inbox_message_id': id - 1, 'unread_count': unread},
    ];

/// What TDLib says as an account's chats come: each of 120 people and the chat with them, 80 groups and 60 channels,
/// every chat followed by its last message with its place.
Iterable<Json> _tgArriving() sync* {
  var at = 0;
  for (var i = 0; i < 120; i++) {
    yield {'@type': 'updateUser', 'user': _tgUser(1001 + i, contact: i.isEven)};
    yield _tgChat(1001 + i);
    yield _tgLast(1001 + i, from: 1001 + i, at: at += 60);
  }
  for (var i = 0; i < 140; i++) {
    yield _tgChat(-2001 - i, channel: i >= 80);
    yield _tgLast(-2001 - i, from: i < 80 ? 1001 + i : null, at: at += 60);
  }
}

/// Telegram signed in, TDLib stood in for; [pages]: whether it answers for the first pages of chats.
Future<(Telegram, FakeTd)> _telegram(Directory dir, {bool pages = true}) async {
  final td = FakeTd();
  td.answer = (r) => switch (r['@type']) {
        'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Matt'},
        'loadChats' => pages ? {'@type': 'error', 'code': 404, 'message': 'Not Found'} : null,
        _ => {'@type': 'ok'},
      };
  final tg = Telegram(apiId: 1, apiHash: 'h', folder: dir.path, transport: () async => td)..listStore = AppState();
  await tg.start(AppState());
  await tg.begin();
  td.auth('authorizationStateReady');
  return (tg, td);
}

// --- the Human check ----------------------------------------------------------------------------------------------------

/// The Human check watching [n], guarding it since [since] (milliseconds), with the chats [known] and [held] kept from
/// before.
HumanCheck _checked(InboxNetwork n, {required int since, Iterable<String> known = const [], Iterable<String> held = const []}) {
  final kept = {
    HumanCheck.keyOf(n.id): jsonEncode({'since': since, 'known': [...known], 'chats': {for (final id in held) id: {'s': 'failed', 't': 'Someone', 'at': since}}}),
  };
  return HumanCheck.instance = HumanCheck(
    choices: () => HumanCheckChoices(networks: {n.id}), read: (k) => kept[k] ?? '', write: (k, v) => kept[k] = v, //
    now: () => DateTime.fromMillisecondsSinceEpoch(since + 1000),
  )..watch(Inbox.of([n]));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => null);
    dir = Directory.systemTemp.createTempSync('perf-audit6-inbox4');
  });
  tearDown(() {
    Inbox.instance = null;
    HumanCheck.instance = null;
    InboxNetwork.holding = null;
    dir.deleteSync(recursive: true);
  });

  group('inbox41: a receipt', () {
    test('a message to a WhatsApp group of 30, delivered to each and read by each, the open chat read after every receipt', () async {
      final (n, helper) = await _whatsapp(dir);
      addTearDown(n.dispose);
      for (var m = 0; m < 200; m++) {
        helper.event(_said(wa.crew, 'M$m', 'Message $m', group: true, from: m.isOdd ? wa.me : wa.jo, name: m.isOdd ? '' : 'Jo Park', mine: m.isOdd, ts: _t0 + m));
      }
      await settle();
      final heard = _Heard(n, wa.crew);
      final made = _Made<InboxMessage>()..take(n.messagesOf(wa.crew));
      expect(made.count, 200);
      KeptWriter.debugSaves = 0;
      for (var i = 0; i < 60; i++) {
        helper.event({'ev': 'receipt', 'chat': wa.crew, 'from': '1555020${i % 30}@s.whatsapp.net', 'kind': i < 30 ? 'delivered' : 'read', 'ids': ['M199']});
        await settle();
        made.take(n.messagesOf(wa.crew));
      }
      perf('inbox41', 'WhatsApp: tellings of the whole network for the 60 receipts of one message in a group of 30', heard.all, 'notifications', most: 0);
      perf('inbox41', 'WhatsApp: tellings of the open chat\'s page for them', heard.page, 'notifications', most: 0);
      perf('inbox41', 'WhatsApp: messages made again for them, the chat of 200 read after each', made.count - 200, 'messages', most: 0);
      perf('inbox41', 'WhatsApp: times the kept chats were asked to be written for them', KeptWriter.debugSaves, 'saves');
      // Once as the first has it, once as the first has read it.
      expect(KeptWriter.debugSaves, 2);
      expect((n.messagesOf(wa.crew).last.id, n.messagesOf(wa.crew).last.state), ('M199', 'sent'));
    });

    test('one message read by two people, in a group on Signal, Messenger and Matrix', () async {
      final (signal, s) = await _signal(dir);
      final (messenger, h) = await _account(dir, messengerService);
      final (matrix, x) = await _matrix(dir);
      await settle();
      s.event(_said('g1', '', 'Hi all', group: true, from: '', name: '', mine: true, ts: _t0));
      h.event(_said('g1', 'm1', 'Hi all', group: true, from: 'me-1', name: 'Matt', mine: true));
      x.event(mx.msg('!r0:s', r'$m1', from: mx.me, text: 'Hi all', ts: _t0));
      await settle();
      for (final (n, chat, receipt) in <(InboxNetwork, String, void Function(String))>[
        (signal, 'g1', (who) => s.event({'ev': 'receipt', 'from': 'aci-$who', 'kind': 'read', 'ts': [_t0]})),
        (messenger, 'g1', (who) => h.event({'ev': 'receipt', 'chat': 'g1', 'from': who, 'id': 'm1', 'kind': 'read'})),
        (matrix, '!r0:s', (who) => x.event({'ev': 'receipt', 'room': '!r0:s', 'from': '@$who:s', 'id': r'$m1'})),
      ]) {
        addTearDown(n.dispose);
        expect(n.messagesOf(chat).single.state, 'sent');
        final heard = _Heard(n, chat);
        KeptWriter.debugSaves = 0;
        for (final who in ['jo', 'sam']) {
          receipt(who);
          await settle();
        }
        perf('inbox41', '${n.name}: tellings of the whole network for two receipts of one message', heard.all, 'notifications', most: 0);
        perf('inbox41', '${n.name}: times the kept chats were asked to be written for them', KeptWriter.debugSaves, 'saves');
        expect(KeptWriter.debugSaves, 1);
        expect(n.messagesOf(chat).single.state, 'sent');
      }
    });

    test('30 people read someone else\'s message in a Matrix room', () async {
      final (n, helper) = await _matrix(dir);
      addTearDown(n.dispose);
      await settle();
      for (var m = 0; m < 50; m++) {
        helper.event(mx.msg('!r0:s', '\$m$m', text: 'Message $m', ts: _t0 + m));
      }
      await settle();
      final heard = _Heard(n, '!r0:s');
      KeptWriter.debugSaves = 0;
      for (var i = 0; i < 30; i++) {
        helper.event({'ev': 'receipt', 'room': '!r0:s', 'from': '@p$i:s', 'id': r'$m49'});
        await settle();
      }
      perf('inbox41', 'Matrix: tellings of the whole network for 30 receipts of someone else\'s message', heard.all, 'notifications', most: 0);
      perf('inbox41', 'Matrix: times the kept chats were asked to be written for them', KeptWriter.debugSaves, 'saves', most: 0);
    });

    testWidgets('an open chat, as one of its messages is read', (tester) async {
      final (n, helper) = await _whatsapp(dir);
      Inbox.instance = Inbox.of([n]);
      for (var m = 0; m < 200; m++) {
        helper.event(_said(wa.crew, 'M$m', 'Message $m', group: true, from: m.isOdd ? wa.me : wa.jo, name: m.isOdd ? '' : 'Jo Park', mine: m.isOdd, ts: _t0 + m * 1000));
      }
      await tester.pump();
      await pumpScreen(tester, await loadSheet(tester), InboxChatScreen(network: n, chatId: wa.crew), AppState());
      expect(find.textContaining('Message 199', findRichText: true), findsOneWidget);
      var lines = 0, all = 0;
      debugOnRebuildDirtyWidget = (e, _) {
        all++;
        if (e.widget is InboxLine || '${e.widget.runtimeType}' == '_InboxBubble') lines++;
      };
      try {
        helper.event({'ev': 'receipt', 'chat': wa.crew, 'from': wa.jo, 'kind': 'read', 'ids': ['M199']});
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
      } finally {
        debugOnRebuildDirtyWidget = null;
      }
      perf('inbox41', 'WhatsApp: lines of an open chat drawn again as one message is read', lines, 'builds', most: 0);
      perf('inbox41', 'WhatsApp: widgets of an open chat built again as one message is read', all, 'builds', most: 0);
      await tester.pumpWidget(const SizedBox.shrink());
      n.dispose();
    });

    test('what each network keeps of a receipt: brought, then read, and never back', () async {
      final (signal, s) = await _signal(dir);
      final (whatsapp, w) = await _whatsapp(dir);
      final (messenger, h) = await _account(dir, messengerService);
      final (matrix, x) = await _matrix(dir);
      await settle();
      s.event(_said('g1', '', 'Hi', group: true, from: '', name: '', mine: true, ts: _t0));
      w.event(_said(wa.crew, 'm1', 'Hi', group: true, from: wa.me, name: '', mine: true));
      h.event(_said('g1', 'm0', 'Earlier', group: true, from: 'me-1', name: 'Matt', mine: true, ts: _t0 - 5));
      h.event(_said('g1', 'm1', 'Hi', group: true, from: 'me-1', name: 'Matt', mine: true));
      x.event(mx.msg('!r0:s', r'$m0', from: mx.me, text: 'Earlier', ts: _t0 - 5));
      x.event(mx.msg('!r0:s', r'$m1', from: mx.me, text: 'Hi', ts: _t0));
      await settle();
      for (final (n, flush, path, chat, receipt) in <(InboxNetwork, void Function(), String, String, void Function(String))>[
        (signal, signal.flush, '${dir.path}/signal', 'g1', (kind) => s.event({'ev': 'receipt', 'from': 'aci-jo', 'kind': kind, 'ts': [_t0]})),
        (whatsapp, whatsapp.flush, '${dir.path}/whatsapp', wa.crew, (kind) => w.event({'ev': 'receipt', 'chat': wa.crew, 'from': wa.jo, 'kind': kind, 'ids': ['m1']})),
        (messenger, messenger.flush, dir.path, 'g1', (kind) => h.event({'ev': 'receipt', 'chat': 'g1', 'from': 'jo', 'id': 'm1', 'kind': kind})),
        (matrix, matrix.flush, '${dir.path}/matrix', '!r0:s', (kind) => x.event({'ev': 'receipt', 'room': '!r0:s', 'from': '@jo:s', 'id': r'$m1'})),
      ]) {
        addTearDown(n.dispose);
        final states = <String>{};
        for (final kind in ['delivered', 'read', 'delivered', 'read']) {
          receipt(kind);
          await settle();
          flush();
          final kept = jsonDecode(File('$path/chats.json').readAsStringSync()) as Map;
          states.add([for (final m in (kept['messages'] as Map)[chat] as List) (m as Map)['state']].join(' '));
          expect({for (final m in n.messagesOf(chat)) m.state}, {'sent'});
        }
        expect(states, switch (n.id) { 'matrix' => {'read read'}, 'messenger' => {'delivered delivered', 'read read'}, _ => {'delivered', 'read'} }, reason: n.name);
      }
    });

    test('Signal: a receipt for a message still going, or taken for not sent, is told, and it reads as sent', () async {
      final (n, helper) = await _signal(dir);
      addTearDown(n.dispose);
      await settle();
      final states = <String>[];
      n.addListener(() => states.add(n.messagesOf('aci-jo').last.state));
      final going = n.send('aci-jo', 'On my way');
      expect(states, ['sending']);
      helper.event({'ev': 'receipt', 'from': 'aci-jo', 'kind': 'delivered', 'ts': [int.parse(n.messagesOf('aci-jo').last.id)]});
      await going;
      expect(states, ['sending', 'sent', 'sent']);
      helper.answer = (r) => throw StateError('No answer');
      await n.send('aci-jo', 'And again');
      expect(states.skip(3), ['sending', 'failed']);
      helper.event({'ev': 'receipt', 'from': 'aci-jo', 'kind': 'read', 'ts': [int.parse(n.messagesOf('aci-jo').last.id)]});
      await settle();
      expect(states.skip(5), ['sent']);
    });

    test('this account\'s own, from its other device: the chat is read here too, and told', () async {
      final (n, helper) = await _slack(dir, chats: 2, held: 1);
      addTearDown(n.dispose);
      helper.event(_said('T1-D1', '1763300001.000001', 'Hello', ts: _t0 + 100000000));
      await settle();
      expect(n.chatById('T1-D1')!.unread, 1);
      final heard = _Heard(n, 'T1-D1');
      helper.event({'ev': 'receipt', 'chat': 'T1-D1', 'from': 'U1', 'id': '1763300001.000001', 'kind': 'read'});
      await settle();
      expect((heard.all, heard.page, n.chatById('T1-D1')!.unread), (1, 1, 0));
    });
  });

  group('inbox42: a name, a face, a file, a send', () {
    test('Slack says a name it has said before 30 times; 200 chats of 50, the list and 21 chats read after each', () async {
      final (n, helper) = await _slack(dir);
      addTearDown(n.dispose);
      const ana = {'ev': 'name', 'id': 'U5', 'name': 'Ana', 'handle': 'ana', 'avatar': '/tmp/ana.png'};
      helper.event(ana);
      await settle();
      _read(n, 'T1-D0');
      final heard = _Heard(n, 'T1-D0');
      AccountHelper.debugChatRows = AccountHelper.debugMade = KeptWriter.debugSaves = 0;
      for (var i = 0; i < 30; i++) {
        helper.event(ana);
        await settle();
        _read(n, 'T1-D0');
      }
      perf('inbox42', 'Slack: tellings of the whole network for 30 names that say what is held', heard.all, 'notifications', most: 0);
      perf('inbox42', 'Slack: rows of the list made again for them (200 chats)', AccountHelper.debugChatRows, 'rows', most: 0);
      perf('inbox42', 'Slack: messages made again for them (21 chats of 50 read after each)', AccountHelper.debugMade, 'messages', most: 0);
      perf('inbox42', 'Slack: times the kept chats were asked to be written for them', KeptWriter.debugSaves, 'saves', most: 0);
      expect(n.shownChats, hasLength(200));
    });

    test('Signal and WhatsApp say a name they have said before 30 times; 20 chats of 50 read after each', () async {
      for (final (:n, :say, :chats) in (await _three(dir)).take(2)) {
        final jo = {'ev': 'name', n.id == 'signal' ? 'aci' : 'jid': chats[3], 'name': 'Jo Park', 'number': '+15550199', 'avatar': '/tmp/jo.png'};
        say(jo);
        await settle();
        final made = _Made<InboxMessage>();
        void read() => [for (final c in chats) made.take(n.messagesOf(c))];
        read();
        expect((made.count, n.chatById(chats[3])!.title), (1000, 'Jo Park'));
        final heard = _Heard(n, chats.first);
        KeptWriter.debugSaves = 0;
        for (var i = 0; i < 30; i++) {
          say(jo);
          await settle();
          read();
        }
        perf('inbox42', '${n.name}: tellings of the whole network for 30 names that say what is held', heard.all, 'notifications', most: 0);
        perf('inbox42', '${n.name}: messages made again for them (20 chats of 50 read after each)', made.count - 1000, 'messages', most: 0);
        perf('inbox42', '${n.name}: times the kept chats were asked to be written for them', KeptWriter.debugSaves, 'saves', most: 0);
      }
    });

    test('Slack: a new face of one of 200 people written with, said and asked for', () async {
      final (n, helper) = await _slack(dir, members: true, answer: (r) => r['op'] == 'who' ? {'id': r['who'], 'avatar': '/tmp/${r['who']}.png'} : null);
      addTearDown(n.dispose);
      _read(n, 'T1-D0');
      final heard = _Heard(n, 'T1-D0');
      for (final (what, who, go) in [
        ('said with a name', 100, () => helper.event({'ev': 'name', 'id': 'U100-p', 'name': 'Person 100', 'avatar': '/tmp/U100-p.png'})),
        ('asked for as it is drawn', 101, () => n.requestFace('U101-p', chat: 'T1-D101')),
      ]) {
        heard.all = heard.page = AccountHelper.debugChatRows = AccountHelper.debugMade = 0;
        expect(n.chatById('T1-D$who')!.avatar, isNull);
        go();
        await settle();
        _read(n, 'T1-D0');
        perf('inbox42', 'Slack: rows of the list made again for one new face $what (200 chats)', AccountHelper.debugChatRows, 'rows', most: 1);
        perf('inbox42', 'Slack: messages made again for one new face $what (21 chats of 50 read)', AccountHelper.debugMade, 'messages', most: 0);
        // Everyone is told once: a face may be drawn anywhere, an open chat of others included.
        expect((heard.all, heard.page, n.chatById('T1-D$who')!.avatar, n.faceOf('U$who-p')), (1, 1, '/tmp/U$who-p.png', '/tmp/U$who-p.png'));
      }
    });

    test('Slack: a picture brought down that 2 of 20 chats of 50 show, all of them read at the telling; and one sent', () async {
      final (n, helper) = await _slack(dir, chats: 20, answer: (r) => r['op'] == 'send_media' ? {'id': '1763400000.000009', 'ts': _t0 + 90000000} : null);
      addTearDown(n.dispose);
      for (final c in [3, 7]) {
        helper.event(_said('T1-D$c', '176330000$c.000001', '', ts: _t0 + 50000000 + c, media: _picture('u1')));
      }
      await settle();
      void read() => _read(n, 'T1-D0');
      read();
      n.addListener(read);
      AccountHelper.debugMade = 0;
      final path = await n.fileOf(n.messagesOf('T1-D3').last.media.single.fileId);
      read();
      perf('inbox42', 'Slack: messages made again for one picture brought down that 2 of 20 chats show', AccountHelper.debugMade, 'messages', most: 102);
      expect(path, isNotNull);
      expect([for (final c in [3, 7]) n.messagesOf('T1-D$c').last.media.single.path], [path, path]);
      AccountHelper.debugMade = 0;
      await n.sendFiles('T1-D0', [(File('${dir.path}/a.png')..writeAsBytesSync([1, 2, 3])).path]);
      read();
      perf('inbox42', 'Slack: messages made again for one file sent, 20 chats of 50 read at the telling', AccountHelper.debugMade, 'messages', most: 51);
      expect(n.messagesOf('T1-D0'), hasLength(51));
    });

    test('Signal, WhatsApp and Matrix: a message and a file sent in one of 20 chats, all of them read at each telling', () async {
      final file = File('${dir.path}/a.png')..writeAsBytesSync([1, 2, 3]);
      final networks = await _three(dir, answer: (r) => switch (r['op']) {
            'send' => {'id': 'OUT1', 'ts': _t0 + 900000000},
            'send_media' => {'id': 'OUT2', 'ts': _t0 + 900001000, 'pointer': {'key': 'k9', 'kind': 'image'}, 'media': {'mxc': 'mxc://s/9', 'mime': 'image/png', 'name': 'a.png'}},
            _ => null,
          });
      for (final (:n, say: _, :chats) in networks) {
        final made = _Made<InboxMessage>();
        var told = 0;
        void read() => [for (final c in chats) made.take(n.messagesOf(c))];
        read();
        n.addListener(() {
          told++;
          read();
        });
        await n.send(chats.first, 'On my way');
        read();
        perf('inbox42', '${n.name}: messages made again for one message sent, 20 chats of 50 read at each telling', made.count - 1000, 'messages', most: 102);
        expect(told, 2, reason: 'as it goes, and once it has');
        final had = made.count;
        await n.sendFiles(chats.first, [file.path]);
        read();
        perf('inbox42', '${n.name}: messages made again for one file sent, 20 chats of 50 read at the telling', made.count - had, 'messages', most: 52);
        expect(told, 3);
        final sent = [...n.messagesOf(chats.first).skip(50)];
        expect([for (final m in sent) (m.text, m.state, m.mine)], unorderedEquals([('On my way', 'sent', true), ('', 'sent', true)]));
        expect(sent.where((m) => m.media.isNotEmpty).single.media.single.path, isNotNull);
      }
    });

    test('a send that fails: every open chat is told, for each says why at its foot', () async {
      for (final (:n, say: _, :chats) in await _three(dir, answer: (r) => r['op'] == 'send' ? throw StateError('Refused') : null)) {
        final heard = <String?>[];
        n.changesFor(chats[1]).addListener(() => heard.add(n.error));
        await n.send(chats.first, 'No use');
        expect(heard, [contains('Refused')], reason: n.name);
        expect(n.messagesOf(chats.first).last.state, 'failed');
      }
    });

    test('a person\'s name in a title, a line and a quote, there as the listeners are told', () async {
      final (n, helper) = await _account(dir, messengerService, answer: (r) => switch (r['op']) {
            'chats' => [
              {'id': 'two', 'group': false, 'members': [{'id': 'U5'}], 'last': _t0 + 3},
              {'id': 'crew', 'group': true, 'members': [{'id': 'U5'}, {'id': 'U6', 'name': 'Ben'}], 'last': _t0 + 2},
              {'id': 'other', 'group': false, 'title': 'Other', 'last': _t0 + 1},
            ],
            _ => null,
          });
      addTearDown(n.dispose);
      helper.event(_said('two', 'm1', 'Hi', from: 'U5', name: ''));
      helper.event(_said('crew', 'm2', 'Hello', group: true, from: 'U5', name: ''));
      helper.event(_said('other', 'm3', 'Yes', from: 'U7', name: 'Cara', quote: {'id': 'm0', 'from': 'U5', 'text': 'Shall we?'}));
      await settle();
      List<Object?> shown() => [n.chatById('two')!.title, n.chatById('crew')!.title, n.messagesOf('two').single.sender, n.messagesOf('crew').single.sender, n.messagesOf('other').single.replySender];
      expect(shown(), ['Messenger chat', 'Ben', '', '', null]);
      final told = <List<Object?>>[];
      n.addListener(() => told.add(shown()));
      Future<List<List<Object?>>> after(Json e) async {
        told.clear();
        helper.event({'ev': 'name', 'id': 'U5', ...e});
        await settle();
        return [...told];
      }

      // A handle stands in where there is no name, and never for one.
      expect(await after({'handle': 'ana'}), [['@ana', '@ana, Ben', '@ana', '@ana', '@ana']]);
      expect(await after({'name': 'Ana'}), [['Ana', 'Ana, Ben', 'Ana', 'Ana', 'Ana']]);
      await after({'handle': 'ana', 'name': ' '});
      expect(shown().first, 'Ana');
      expect(await after({'name': 'Anna'}), [['Anna', 'Anna, Ben', 'Anna', 'Anna', 'Anna']]);
      // A new handle shows in no chat, and is told: a list of people has it.
      expect(await after({'handle': 'anna'}), hasLength(1));
      expect([for (final c in n.directory) if (c.id == 'U5') (c.name, c.handle)], [('Anna', '@anna')]);
      // A face, in the row of a chat of two and in no group's.
      expect(await after({'avatar': '/tmp/anna.png'}), hasLength(1));
      expect((n.chatById('two')!.avatar, n.chats.first.avatar, n.chatById('crew')!.avatar, n.faceOf('U5')), ('/tmp/anna.png', '/tmp/anna.png', null, '/tmp/anna.png'));
    });

    test('Discord: a face come with a voice channel, in the row of the chat with that person', () async {
      final (n, helper) = await _account(dir, discordService, answer: (r) => switch (r['op']) {
            'workspaces' => [{'id': '10', 'name': 'Server', 'me': 'me-1', 'connected': true}],
            'chats' => [for (var i = 5; i < 8; i++) {'id': '5$i', 'members': [{'id': '$i', 'name': 'Person $i'}], 'group': false, 'last': _t0 + i}],
            'voice_channels' => [
              {'id': 'v1', 'name': 'Lounge', 'people': [{'id': '7', 'name': 'Person 7', 'avatar': '/tmp/7.png'}]},
            ],
            _ => null,
          });
      addTearDown(n.dispose);
      String? face(int i) => n.chatById('5$i')!.avatar;
      expect([face(5), face(6), face(7)], [null, null, null]);
      var told = 0;
      n.addListener(() => told++);
      helper.event({'ev': 'voice_avatar', 'id': '5', 'avatar': '/tmp/5.png'});
      await settle();
      expect((told, face(5)), (1, '/tmp/5.png'));
      helper.event({'ev': 'voice_member', 'person': {'id': '6', 'avatar': '/tmp/6.png'}});
      await settle();
      expect((told, face(6)), (2, '/tmp/6.png'));
      await n.readVoiceChannels('10');
      expect((told, face(7), n.voiceChannels('10').single.people.single.name), (3, '/tmp/7.png', 'Person 7'));
      // The same face again is no news.
      helper.event({'ev': 'voice_avatar', 'id': '5', 'avatar': '/tmp/5.png'});
      await settle();
      expect(told, 3);
    });

    test('Signal and WhatsApp: a person known by a number, whose number changes, who is named, who has a face', () async {
      final (signal, s) = await _signal(dir);
      final (whatsapp, w) = await _whatsapp(dir);
      await settle();
      for (final (n, event, key, who, group, unnamed) in <(InboxNetwork, void Function(Json), String, String, String, String)>[
        (signal, s.event, 'aci', 'aci-9', 'g1', 'Signal contact'),
        (whatsapp, w.event, 'jid', '777@lid', wa.crew, 'WhatsApp contact'),
      ]) {
        addTearDown(n.dispose);
        event(_said(who, 'a1', 'Hi', from: who, name: '', ts: _t0 + 1));
        event(_said(group, 'a2', 'Hello', group: true, from: who, name: '', ts: _t0 + 2));
        await settle();
        (String, String) shown() => (n.chatById(who)!.title, n.messagesOf(group).single.sender);
        expect(shown(), (unnamed, ''), reason: n.name);
        final told = <(String, String)>[];
        n.addListener(() => told.add(shown()));
        Future<List<(String, String)>> after(Json e) async {
          told.clear();
          event(e);
          await settle();
          return [...told];
        }

        // By the address book's number first, then by the one said since; no line in a group is headed by a number.
        expect(await after({'ev': 'contacts', 'list': [{key: who, 'number': '+15550101'}]}), [('+15550101', '')]);
        expect(await after({'ev': 'name', key: who, 'number': '+15550102'}), [('+15550102', '')]);
        expect(await after({'ev': 'name', key: who, 'name': 'Jo Park', 'number': '+15550102'}), [('Jo Park', 'Jo Park')]);
        expect(await after({'ev': 'name', key: who, 'name': 'Joanne Park'}), [('Joanne Park', 'Joanne Park')]);
        expect(await after({'ev': 'name', key: who, 'name': ''}), isEmpty);
        expect(await after({'ev': 'name', key: who, 'avatar': '/tmp/jo.png'}), hasLength(1));
        expect((n.chatById(who)!.avatar, n.faceOf(who)), ('/tmp/jo.png', '/tmp/jo.png'));
        expect(n.contacts.single.name, 'Joanne Park');
      }
    });

    test('Signal, WhatsApp and Matrix: a picture brought down is there as the listeners are told, in every chat that shows it', () async {
      final networks = await _three(dir, answer: (r) {
        if (r['op'] == 'download') File('${r['path']}').writeAsBytesSync([1, 2, 3]);
        return null;
      });
      for (final (:n, :say, :chats) in networks) {
        for (final c in [2, 5]) {
          say(n.id == 'matrix'
              ? mx.msg(chats[c], '\$p$c', text: '', ts: _t0 + 50000000, media: _picture('u1'))
              : _said(chats[c], 'P$c', '', from: chats[c], ts: _t0 + 50000000, media: _picture('u1')));
        }
        await settle();
        final made = _Made<InboxMessage>();
        final paths = <Object?>[];
        List<String?> shown() => [for (final c in [2, 5]) n.messagesOf(chats[c]).last.media.single.path];
        void read() => [for (final c in chats) made.take(n.messagesOf(c))];
        read();
        expect(made.count, 1002);
        expect(shown(), [null, null]);
        n.addListener(() {
          read();
          paths.add(shown());
        });
        final path = await n.fileOf(n.messagesOf(chats[2]).last.media.single.fileId);
        read();
        perf('inbox42', '${n.name}: messages made again for one picture brought down that 2 of 20 chats of 50 show', made.count - 1002, 'messages', most: 102);
        expect(path, isNotNull);
        expect(paths, [[path, path]]);
      }
    });
  });

  group('inbox43: whether a chat is a contact\'s', () {
    test('Telegram: 300 contacts, one stranger\'s chat held; 100 messages come to other chats, three things said of each', () async {
      final (tg, td) = await _telegram(dir);
      addTearDown(tg.dispose);
      await settle();
      expect(tg.state, InboxState.ready);
      for (var i = 0; i < 300; i++) {
        td.say({'@type': 'updateUser', 'user': _tgUser(1001 + i, contact: true, photo: 5001 + i)});
      }
      td.say({'@type': 'updateUser', 'user': _tgUser(9001)});
      for (final (i, id) in [for (var i = 0; i < 100; i++) 1001 + i, 9001].indexed) {
        td.say(_tgChat(id));
        td.say(_tgLast(id, from: id, at: i));
      }
      await settle();
      expect(tg.chats, hasLength(101));
      InboxNetwork.debugContactLists = 0;
      td.sent.clear();
      final check = _checked(tg, since: (_tg0 - 1000) * 1000, held: ['9001']);
      var told = 0;
      tg.addListener(() => told++);
      for (var i = 0; i < 100; i++) {
        for (final e in _tgIncoming(1001 + i, 10, at: 1000 + i)) {
          td.say(e);
          await settle();
        }
      }
      expect(told, 300);
      perf('inbox43', 'Telegram: times the whole list of 300 contacts was made and sorted as the Human check began to watch and 100 messages came to other chats, one chat held', InboxNetwork.debugContactLists, 'lists', most: 0);
      perf('inbox43', 'Telegram: pictures asked for by making those lists, of contacts nobody looks at', td.types.where((t) => t == 'downloadFile').length, 'requests', most: 0);
      expect(check.held(tg), {'9001'});
      expect(tg.shownChats, hasLength(100));
    });

    test('Signal: one unanswered chat begun by a contact; 100 messages come to others', () async {
      final (n, helper) = await _signal(dir);
      addTearDown(n.dispose);
      await settle();
      helper.event({'ev': 'contacts', 'list': [for (var c = 0; c < 200; c++) {'aci': 'aci-$c', 'name': 'Person $c', 'number': '+1555${1000 + c}'}]});
      for (var c = 0; c < 20; c++) {
        helper.event(_said('aci-$c', '', 'Hi', from: 'aci-$c', name: 'Person $c', ts: _t0 + c));
      }
      await settle();
      final check = _checked(n, since: _t0 - 1000, known: [for (var c = 1; c < 20; c++) 'aci-$c']);
      InboxNetwork.debugContactLists = 0;
      for (var i = 0; i < 100; i++) {
        helper.event(_said('aci-${1 + i % 19}', '', 'More', from: 'aci-${1 + i % 19}', name: 'Person ${1 + i % 19}', ts: _t0 + 1000 + i));
        await settle();
      }
      perf('inbox43', 'Signal: times the whole list of 200 contacts was made and sorted for 100 messages, one chat begun by a contact and not answered', InboxNetwork.debugContactLists, 'lists', most: 0);
      expect(check.held(n), isEmpty);
      expect(n.shownChats, hasLength(20));
    });

    test('Telegram: who may be held: someone who is no contact, and no bot, group or Telegram itself', () async {
      final (tg, td) = await _telegram(dir);
      addTearDown(tg.dispose);
      await settle();
      for (final u in [_tgUser(1), _tgUser(2001, contact: true), _tgUser(2002), _tgUser(2003, bot: true), _tgUser(2004, bot: true, contact: true), _tgUser(777000)]) {
        td.say({'@type': 'updateUser', 'user': u});
      }
      // 2005: a chat whose person TDLib has not described yet.
      for (final (i, id) in [1, 2001, 2002, 2003, 2004, 2005, 777000, -2001].indexed) {
        td.say(_tgChat(id));
        td.say(_tgLast(id, from: id > 0 ? id : null, at: i));
      }
      await settle();
      const all = HumanCheckChoices(networks: {'telegram'}, groups: true), people = HumanCheckChoices(networks: {'telegram'});
      final may = {for (final c in tg.chats) c.id: (HumanCheck.candidate(tg, c, people), HumanCheck.candidate(tg, c, all))};
      expect(may, {
        '1': (true, true), '2001': (false, false), '2002': (true, true), '2003': (false, false), '2004': (false, false), '2005': (false, false), '777000': (false, false), '-2001': (false, false), //
      });
    });

    test('whether one id is a contact\'s: as the list of contacts has it, whoever it is', () async {
      final (tg, td) = await _telegram(dir);
      final (signal, s) = await _signal(dir);
      final (whatsapp, w) = await _whatsapp(dir);
      for (final n in <InboxNetwork>[tg, signal, whatsapp]) {
        addTearDown(n.dispose);
      }
      final answer = td.answer;
      // Contacts by Telegram's own list: 2006 and 2007 are not described yet, the rest are said below.
      td.answer = (r) => switch (r['@type']) {
            'getContacts' => {'@type': 'users', 'user_ids': [1, 2001, 2003, 2006, 2007, 777000]},
            'getUser' => {'@type': 'error', 'code': 404, 'message': 'Not Found'},
            _ => answer(r),
          };
      td.auth('authorizationStateReady');
      await settle();
      Map<String, bool> as(InboxNetwork n, List<String> ids) {
        final listed = {for (final id in ids) id: n.contacts.any((k) => k.id == id)};
        expect({for (final id in ids) id: n.hasContact(id)}, listed, reason: n.name);
        return listed;
      }

      const asked = ['1', '2001', '2002', '2003', '2004', '2006', '777000', '-2001', '-100', '0', '', 'abc', '02001', '+2001', ' 2001', '2001 '];
      expect(as(tg, asked).values, everyElement(isFalse));
      for (final u in [_tgUser(1, contact: true), _tgUser(2001, contact: true), _tgUser(2002), _tgUser(2003, contact: true, bot: true), _tgUser(2004, contact: true), _tgUser(777000, contact: true)]) {
        td.say({'@type': 'updateUser', 'user': u});
      }
      await settle();
      expect(as(tg, asked), {for (final id in asked) id: id == '2001' || id == '2004'});
      td.say({'@type': 'updateUser', 'user': _tgUser(2006, contact: true)});
      td.say({'@type': 'updateUser', 'user': _tgUser(2001)});
      await settle();
      expect(as(tg, asked), {for (final id in asked) id: id == '2004' || id == '2006'});

      for (final (n, event, key, me, jo, sam) in <(InboxNetwork, void Function(Json), String, String, String, String)>[
        (signal, s.event, 'aci', 'aci-me', 'aci-jo', 'aci-sam'),
        (whatsapp, w.event, 'jid', wa.me, wa.jo, wa.sam),
      ]) {
        final who = [me, jo, sam, 'g1', '', 'nobody'];
        event({'ev': 'linked', key: me, 'number': '+15550100'});
        event(_said(sam, 'a1', 'Hi', from: sam, name: 'Sam'));
        await settle();
        expect(as(n, who), {for (final id in who) id: false});
        event({'ev': 'contacts', 'list': [{key: me, 'name': 'Matt'}, {key: jo, 'name': 'Jo', 'number': '+15550111'}, {key: sam, 'name': 'Sam'}]});
        await settle();
        expect(as(n, who), {for (final id in who) id: id == jo || id == sam});
        await n.signOut();
        expect(as(n, who), {for (final id in who) id: false});
      }
    });

    test('a stranger held who is made a contact is let in at the same look; one taken out of the contacts may be held', () async {
      final (tg, td) = await _telegram(dir);
      final (signal, s) = await _signal(dir);
      final (whatsapp, w) = await _whatsapp(dir);
      await settle();
      for (final e in [{'@type': 'updateUser', 'user': _tgUser(9001)}, _tgChat(9001), _tgLast(9001, from: 9001, at: 1)]) {
        td.say(e);
      }
      s.event(_said('aci-9', '', 'Hi', from: 'aci-9', name: 'Sam', ts: _tg0 * 1000));
      w.event(_said(wa.sam, 's1', 'Hi', from: wa.sam, name: 'Sam', ts: _tg0 * 1000));
      await settle();
      for (final (n, chat, befriend) in <(InboxNetwork, String, void Function())>[
        (tg, '9001', () => td.say({'@type': 'updateUser', 'user': _tgUser(9001, contact: true)})),
        (signal, 'aci-9', () => s.event({'ev': 'contacts', 'list': [{'aci': 'aci-9', 'name': 'Sam'}]})),
        (whatsapp, wa.sam, () => w.event({'ev': 'contacts', 'list': [{'jid': wa.sam, 'name': 'Sam'}]})),
      ]) {
        addTearDown(n.dispose);
        final check = _checked(n, since: (_tg0 - 1000) * 1000, held: [chat]);
        expect(check.held(n), {chat}, reason: n.name);
        expect(n.shownChats, isEmpty, reason: n.name);
        var looks = 0;
        n.addListener(() => looks++);
        befriend();
        await settle();
        expect(check.held(n), isEmpty, reason: n.name);
        expect((looks, n.shownChats.length), (1, 1), reason: n.name);
      }
      // No contact any more: a chat not known from before may be held again.
      td.say({'@type': 'updateUser', 'user': _tgUser(9001)});
      await settle();
      expect(HumanCheck.candidate(tg, tg.chats.single, const HumanCheckChoices(networks: {'telegram'})), isTrue);
    });
  });

  group('inbox44: Telegram\'s first pages', () {
    testWidgets('200 chats, 60 channels and 120 people come as the first pages are asked for, on a phone', (tester) async {
      final (tg, td) = await _telegram(dir, pages: false);
      addTearDown(tg.dispose);
      await tester.pump();
      _checked(tg, since: (_tg0 + 1000000) * 1000);
      var told = 0;
      tg.addListener(() => told++);
      Telegram.debugLists = 0;
      // Four things said in each millisecond, by the test's own clock.
      for (final (i, e) in _tgArriving().indexed) {
        td.say(e);
        if (i % 4 == 3) await tester.pump(const Duration(milliseconds: 1));
      }
      await tester.pump(const Duration(milliseconds: 40));
      perf('inbox44', 'tellings of the whole network as 200 chats, 60 channels and 120 people come at a phone\'s start, the first pages still coming', told, 'notifications', most: 20);
      perf('inbox44', 'times the list of chats was made and sorted for that start', Telegram.debugLists, 'lists', most: 20);
      expect(tg.chats, hasLength(200));
      for (var page = 0; page < 2; page++) {
        td.say({'@type': 'error', 'code': 404, '@extra': td.sent.lastWhere((r) => r['@type'] == 'loadChats')['@extra']});
        await tester.pump();
      }
      // All there: from now on each thing said is told at once.
      told = 0;
      td.say(_tgLast(1001, from: 1001, at: 900000, message: 9));
      await tester.pump();
      expect((told, tg.chats.first.id), (1, '1001'));
    });
  });

  group('inbox45: the kept chats read as a network starts', () {
    for (final name in ['Slack', 'Signal', 'WhatsApp', 'Matrix']) {
      test('$name: 60 chats of 400 messages', () async {
        final file = File('${dir.path}/chats.json')..writeAsStringSync(jsonEncode(_kept(name)));
        final kept = file.readAsStringSync();
        final (n, say) = _opened(name, dir.path);
        addTearDown(n.dispose);
        debugKeptRead = 0;
        await n.start(AppState());
        perf('inbox45', '$name: characters of its kept chats made into maps on the isolate that draws, as it starts (60 chats of 400 messages, a file of ${file.lengthSync()} bytes)', debugKeptRead, 'characters', most: 0);
        expect(n.chats, hasLength(60));
        expect({for (final c in n.chats) n.messagesOf(c.id).length}, {400});
        expect((n.chats.first.title, n.chats.first.snippet, n.messagesOf(n.chats.first.id).last.sender), ('Person 59', 'Message 399 of chat 59, with a few more words to make it a line.', 'Person 59'));

        // All it holds, as it writes it once a message has come.
        Future<String> written(InboxNetwork n, void Function(Json) say) async {
          say(name == 'Matrix' ? mx.msg('!r1:s', r'$new', ts: _t0 + 900000) : _said('new', 'M-new', 'Hello', ts: _t0 + 900000));
          await settle();
          switch (n) {
            case AccountHelper a: a.flush();
            case Signal s: s.flush();
            case WhatsApp w: w.flush();
            case Matrix m: m.flush();
          }
          return file.readAsStringSync();
        }

        final first = await written(n, say);
        expect(first, isNot(kept));
        // Another one, whose file is written again as its helper is asked for: what was read of it elsewhere is not
        // taken, it is read again in place, and all it holds is the same.
        file.writeAsStringSync(kept);
        debugKeptRead = 0;
        final (other, tell) = _opened(name, dir.path, asked: () => file.setLastModifiedSync(DateTime(2026)));
        addTearDown(other.dispose);
        await other.start(AppState());
        expect(debugKeptRead, kept.length);
        expect(await written(other, tell) == first, isTrue);
      });
    }
  });

  group('inbox46: the kept chats of a helper\'s account written', () {
    late Duration after, within;
    setUp(() {
      after = AccountHelper.saveAfter;
      within = AccountHelper.saveWithin;
      AccountHelper.saveAfter = AccountHelper.saveWithin = const Duration(minutes: 5);
    });
    tearDown(() {
      AccountHelper.saveAfter = after;
      AccountHelper.saveWithin = within;
      KeptWriter.holdForTest = null;
    });

    test('a timed save of 200 chats of 200 messages', () async {
      final (n, helper) = await _slack(dir, held: 200);
      addTearDown(n.dispose);
      final file = File('${dir.path}/chats.json');
      expect(file.existsSync(), isFalse);
      AccountHelper.debugMadeAtOnce = 0;
      AccountHelper.saveAfter = const Duration(milliseconds: 10);
      helper.event({'ev': 'name', 'id': 'U5', 'name': 'Ana'});
      for (var i = 0; i < 3000 && !file.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      perf('inbox46', 'size of the file a timed save writes (200 chats of 200 messages, one byte a character)', file.lengthSync(), 'bytes');
      perf('inbox46', 'the most of it made into JSON in one go on the isolate that draws', AccountHelper.debugMadeAtOnce, 'bytes', most: 128 * 1024);
      final kept = jsonDecode(file.readAsStringSync()) as Map;
      expect([for (final list in (kept['messages'] as Map).values) (list as List).length], List.filled(200, 200));
      expect((kept['names'] as Map)['U5'], 'Ana');
    });

    /// Something changes, and what is kept is written by a timer that has not to wait.
    void timed(FakeHelper helper) {
      AccountHelper.debugMadeAtOnce = 0;
      AccountHelper.saveAfter = Duration.zero;
      helper.event({'ev': 'name', 'id': 'U5', 'name': 'Ana'});
    }

    /// Slack with 24 chats of 200 messages, all on the disk, and a timed write of one more name standing between two of
    /// its first turns. What comes after waits minutes for a timer of its own.
    Future<(AccountHelper, FakeHelper, File)> between() async {
      final (n, helper) = await _slack(dir, chats: 24, held: 200);
      n.flush();
      timed(helper);
      while (AccountHelper.debugMadeAtOnce == 0) {
        await Future<void>.delayed(Duration.zero);
      }
      AccountHelper.saveAfter = const Duration(minutes: 5);
      final file = File('${dir.path}/chats.json');
      expect(file.readAsStringSync(), isNot(contains('Ana')));
      return (n, helper, file);
    }

    /// Once [file] has the name the timed write is for.
    Future<void> landed(File file) async {
      for (var i = 0; i < 3000 && !(file.existsSync() && file.readAsStringSync().contains('Ana')); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    /// Completes once the write under way has made all it will, or been stopped. It goes no further before [let] does,
    /// where that is given.
    Future<void> made({Future<void>? let}) {
      final begun = Completer<void>();
      KeptWriter.holdForTest = () {
        if (!begun.isCompleted) begun.complete();
        return let ?? Future.value();
      };
      return begun.future;
    }

    Future<void> aMoment() => Future<void>.delayed(const Duration(milliseconds: 100));

    test('made in turns it is the file made in one go, to the byte, and another network opened on it shows the same', () async {
      final (n, helper) = await _slack(dir, chats: 8, held: 200, members: true);
      addTearDown(n.dispose);
      helper.event(_said('T1-D3', 'x1', '\u{1F44D} "so" \\ / \n\t\u0007\u2028 \u00e9 \u6f22', name: 'Zo\u00eb \u{1F44B}', ts: _t0 + 800000, media: _picture('p1')));
      // Half an emoji, as a name or a text cut short leaves it.
      helper.event(_said('T1-D3', 'x2', 'cut \ud83d', ts: _t0 + 800001, quote: {'id': 'x1', 'text': '\udc4d', 'name': ''}));
      for (var m = 0; m < 450; m++) {
        helper.event(_said('T1-D6', 'long-$m', 'Of many, $m', ts: _t0 + 810000 + m));
      }
      helper.event({'ev': 'name', 'id': 'U9', 'name': 'Nia', 'handle': 'nia'});
      await settle();
      timed(helper);
      final file = File('${dir.path}/chats.json');
      await landed(file);
      final inTurns = file.readAsBytesSync();
      expect(AccountHelper.debugMadeAtOnce, lessThan(inTurns.length ~/ 3));
      // A chat said again as it is changes nothing, and has it written; now at once.
      AccountHelper.saveAfter = const Duration(minutes: 5);
      helper.event({'ev': 'chat', 'id': 'T1-D5', 'team': 'T1', 'kind': 'dm'});
      await settle();
      file.deleteSync();
      n.flush();
      expect(listEquals(file.readAsBytesSync(), inTurns), isTrue);
      expect(((jsonDecode(utf8.decode(inTurns)) as Map)['messages'] as Map)['T1-D6'], hasLength(400));

      final (again, _) = _opened('Slack', dir.path);
      addTearDown(again.dispose);
      await again.start(AppState());
      List<Object> rows(InboxNetwork n) => [for (final c in n.chats) (c.id, c.title, c.snippet, c.unread, c.date)];
      List<Object> messages(InboxNetwork n, String chat) => [for (final m in n.messagesOf(chat).reversed.take(400)) (m.id, m.text, m.sender, m.date, m.mine, m.replyText, m.media.length)];
      expect(rows(again), rows(n));
      for (final c in n.chats) {
        expect(messages(again, c.id), messages(n, c.id));
      }
    });

    test('what comes and goes between two turns: each chat in it has its row, and all that row counts', () async {
      final (n, helper, file) = await between();
      addTearDown(n.dispose);
      for (var i = 0; i < 4; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      // In a chat already made, in one that then has as many as it had, in one nobody had written in; and one deleted.
      helper.event(_said('T1-D0', 'new', 'Here now', ts: _t0 + 900000));
      helper.event({'ev': 'deleted', 'chat': 'T1-D2', 'target': n.messagesOf('T1-D2').last.id});
      helper.event(_said('T1-D2', 'instead', 'In its place', ts: _t0 + 900001));
      helper.event(_said('T1-D77', 'first', 'Hello', ts: _t0 + 900002));
      await n.deleteChat('T1-D1');
      expect(file.readAsStringSync(), isNot(contains('Ana')), reason: 'still being made');
      await landed(file);
      final written = file.readAsBytesSync();
      final all = jsonDecode(utf8.decode(written)) as Map, rows = all['chats'] as Map, lists = all['messages'] as Map;
      expect(
        [for (final chat in ['T1-D0', 'T1-D2', 'T1-D77']) ((rows[chat] as Map)['unread'], (lists[chat] as List).length, ((lists[chat] as List).last as Map)['text'])],
        [(1, 201, 'Here now'), (1, 200, 'In its place'), (1, 1, 'Hello')],
      );
      expect(lists.keys, isNot(contains('T1-D1')));
      expect(rows.keys, containsAll(lists.keys));
      // Nothing was changed after: the next write is the same.
      n.flush();
      expect(listEquals(file.readAsBytesSync(), written), isTrue);
    });

    test('an edit between two turns is in the next write', () async {
      final (n, helper, file) = await between();
      addTearDown(n.dispose);
      helper.event({'ev': 'edited', 'chat': 'T1-D0', 'target': n.messagesOf('T1-D0').first.id, 'text': 'Put right'});
      await landed(file);
      expect(n.messagesOf('T1-D0').first.text, 'Put right');
      n.flush();
      expect(file.readAsStringSync(), contains('Put right'));
    });

    test('the file is whole whenever Uplink ends: the one before, or the new one', () async {
      final (n, _, file) = await between();
      addTearDown(n.dispose);
      final before = file.readAsStringSync(), seen = {before};
      var turns = 0;
      while (seen.length == 1 && turns < 100000) {
        await Future<void>.delayed(Duration.zero);
        seen.add(file.readAsStringSync());
        turns++;
      }
      expect(turns, greaterThan(10));
      final lists = [for (final text in seen) (jsonDecode(text) as Map)['messages'] as Map];
      expect([for (final m in lists) [for (final list in m.values) (list as List).length]], List.filled(2, List.filled(24, 200)));
      expect((jsonDecode(seen.last) as Map)['names'], containsPair('U5', 'Ana'));
      expect(File('${file.path}.tmp').existsSync(), isFalse);
    });

    for (final more in [true, false]) {
      test('Uplink goes between two turns, ${more ? 'a message come meanwhile' : 'nothing come meanwhile'}: all of it is on the disk, and stays', () async {
        final (n, helper, file) = await between();
        final done = made();
        if (more) {
          helper.event(_said('T1-D0', 'new', 'Here now', ts: _t0 + 900000));
          await Future<void>.delayed(Duration.zero);
          expect(n.messagesOf('T1-D0').last.text, 'Here now');
        }
        n.dispose();
        final left = file.readAsBytesSync();
        final kept = jsonDecode(utf8.decode(left)) as Map;
        expect((kept['names'] as Map)['U5'], 'Ana');
        expect(((kept['messages'] as Map)['T1-D0'] as List).length, more ? 201 : 200);
        await done;
        await aMoment();
        expect(listEquals(file.readAsBytesSync(), left), isTrue);
        expect(File('${file.path}.tmp').existsSync(), isFalse);
      });
    }

    test('signed out of between two turns: nothing of the account is left, and nothing comes back', () async {
      final (n, _, file) = await between();
      addTearDown(n.dispose);
      final done = made();
      await n.signOut();
      final left = file.readAsStringSync();
      expect(left, isNot(anyOf(contains('Message'), contains('Person'), contains('Ana'), contains('Acme'))));
      await done;
      await aMoment();
      expect(file.readAsStringSync(), left);
      expect(File('${file.path}.tmp').existsSync(), isFalse);
    });

    test('signed out of, or gone, as a write made in turns waits to land: it does not', () async {
      for (final out in [true, false]) {
        final (n, helper, file) = await between();
        final let = Completer<void>();
        await made(let: let.future);
        if (out) {
          final leaving = n.signOut();
          await settle();
          let.complete();
          await leaving;
          expect(file.readAsStringSync(), isNot(contains('Message')));
        } else {
          helper.event(_said('T1-D0', 'new', 'Here now', ts: _t0 + 900000));
          await settle();
          n.dispose();
          let.complete();
        }
        final left = file.readAsBytesSync();
        await aMoment();
        expect(listEquals(file.readAsBytesSync(), left), isTrue);
        if (!out) expect(utf8.decode(left), contains('Here now'));
        expect(File('${file.path}.tmp').existsSync(), isFalse);
        if (out) n.dispose();
        KeptWriter.holdForTest = null;
        for (final f in dir.listSync()) {
          f.deleteSync(recursive: true);
        }
      }
    });

    test('gone as the new file is being written beside the old one: it does not take the place of what was written last', () async {
      final (n, helper, file) = await between();
      // In a chat already made: the file on its way has the words before.
      helper.event({'ev': 'edited', 'chat': 'T1-D0', 'target': n.messagesOf('T1-D0').first.id, 'text': 'Put right'});
      final beside = File('${file.path}.tmp'), was = file.lengthSync();
      while (!beside.existsSync() && file.lengthSync() == was) {
        await Future<void>.delayed(Duration.zero);
      }
      n.dispose();
      final left = file.readAsBytesSync();
      expect(utf8.decode(left), contains('Put right'));
      await aMoment();
      expect(listEquals(file.readAsBytesSync(), left), isTrue);
      expect(beside.existsSync(), isFalse);
    });

    test('a small account, written in one go: what Uplink wrote as it went is not written over by a write begun before', () async {
      final (n, helper) = await _slack(dir, chats: 1, held: 2);
      final let = Completer<void>(), begun = made(let: let.future);
      timed(helper);
      await begun;
      AccountHelper.saveAfter = const Duration(minutes: 5);
      helper.event(_said('T1-D0', 'new', 'Here now', ts: _t0 + 900000));
      await settle();
      n.dispose();
      let.complete();
      await aMoment();
      expect(File('${dir.path}/chats.json').readAsStringSync(), contains('Here now'));
      expect(File('${dir.path}/chats.json.tmp').existsSync(), isFalse);
    });
  });
}

/// What [name] keeps in its chats.json with 60 chats of 400 messages, the 60th the newest.
Json _kept(String name) {
  final matrix = name == 'Matrix';
  String chat(int c) => switch (name) { 'Slack' => 'T1-D$c', 'Signal' => 'aci-$c', 'WhatsApp' => '1555010$c@s.whatsapp.net', _ => '!r$c:s' };
  String person(int c) => switch (name) { 'Slack' => 'U$c-p', 'Matrix' => '@p$c:s', _ => chat(c) };
  return {
    if (matrix) ...{'me': mx.me, 'account': 'Matt', 'verified': false},
    matrix ? 'rooms' : 'chats': {
      for (var c = 0; c < 60; c++)
        chat(c): matrix
            ? {'id': chat(c), 'title': 'Person $c', 'is_direct': true, 'unread': 0, 'ts': _t0 + c * 1000, 'last': {'id': '\$$c-399', 'from': person(c), 'text': 'Message 399 of chat $c, with a few more words to make it a line.', 'ts': _t0 + c * 1000, 'mine': false}}
            : {'unread': 0, 'last': _t0 + c * 1000, if (name == 'Slack') ...{'team': 'T1', 'kind': 'dm', 'members': [{'id': person(c)}]}},
    },
    if (name == 'Slack') 'workspaces': [_acme],
    'messages': {
      for (var c = 0; c < 60; c++)
        chat(c): [
          for (var m = 0; m < 400; m++)
            {'id': matrix ? '\$$c-$m' : 'M$c-$m', 'ts': _t0 + c * 1000 + m, 'from': person(c), if (matrix) 'name': 'Person $c', 'mine': false, 'text': 'Message $m of chat $c, with a few more words to make it a line.', 'media': const <Object?>[], 'state': 'received'},
        ],
    },
    if (!matrix) 'names': {for (var c = 0; c < 60; c++) person(c): 'Person $c'},
    if (name == 'Slack') ...{'avatars': {person(0): '/tmp/0.png'}, 'handles': {person(0): '@zero'}},
    if (name == 'Signal' || name == 'WhatsApp') ...{'numbers': const <String, Object?>{}, 'groups': const <Object?>[]},
    if (matrix) 'end': const <String, Object?>{},
  };
}

/// [name] as Uplink opens it on the chats kept in [folder], its helper not signed in, and how the helper says something:
/// what was kept is still to be read. [asked]: as the helper is asked for.
(InboxNetwork, void Function(Json)) _opened(String name, String folder, {void Function()? asked}) {
  Future<T> link<T>(T helper) async {
    asked?.call();
    return helper;
  }

  switch (name) {
    case 'Slack':
      final h = FakeHelper();
      return (AccountHelper(slackService, link: () => link(h), folder: folder), h.event);
    case 'Signal':
      final h = sig.FakeHelper();
      return (Signal(link: () => link(h), folder: folder), h.event);
    case 'WhatsApp':
      final h = wa.FakeHelper();
      return (WhatsApp(link: () => link(h), folder: folder), h.event);
    default:
      final h = mx.FakeHelper();
      return (Matrix(link: () => link(h), folder: folder), h.event);
  }
}
