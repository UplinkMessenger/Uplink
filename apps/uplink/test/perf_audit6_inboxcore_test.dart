// A loaded machine takes its time over 200 chats; a test cut short would go on counting under the ones after it.
@Timeout(Duration(minutes: 10))
library;

import 'dart:collection';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/alerts.dart';
import 'package:ghost_messaging/inbox/human_check.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/matrix.dart';
import 'package:ghost_messaging/inbox/signal.dart';
import 'package:ghost_messaging/inbox/whatsapp.dart';

import 'inbox_account_helper_test.dart' show FakeHelper, settle;
import 'inbox_matrix_test.dart' as mx;
import 'inbox_signal_test.dart' as sig;
import 'inbox_whatsapp_test.dart' as wa;

/// The sixth performance audit, batch "inboxcore" (lib/inbox): what reading a chat again costs when nothing in it
/// changed, what the Human check and the alerts go over at each event, and how many of the list's rows are made for it.
/// Each measurement prints `PERF|<finding>|<what>|<number>|<unit>`.
void perf(String finding, String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

const _acme = {'id': 'T1', 'name': 'Acme', 'domain': 'acme', 'url': 'https://acme.slack.com/', 'me': 'U1', 'my_name': 'Matt', 'connected': true};
const _t0 = 1763200000000;

/// A message of an account helper's, as its `message` event says it.
Map<String, Object?> _said(String chat, String id, String text, {String from = 'U9', String name = 'Nia', bool mine = false, int? ts, Object? quote, List<Object?> media = const [], Map<String, Object?> more = const {}}) =>
    {'ev': 'message', 'chat': chat, 'group': false, 'id': id, 'from': from, 'name': name, 'mine': mine, 'ts': ts ?? _t0, 'text': text, 'media': media, 'quote': ?quote, ...more};

/// [service] signed in through a stand-in for its helper, with nothing in it yet.
Future<(AccountHelper, FakeHelper)> _account(Directory dir, HelperService service, {Object? Function(Map<String, Object?> r)? answer}) async {
  final helper = FakeHelper()..linked = true;
  helper.answer = (r) => answer?.call(r);
  final n = AccountHelper(service, link: () async => helper, folder: dir.path);
  await n.start(AppState());
  await settle();
  return (n, helper);
}

/// Slack signed in to one workspace with [chats] direct messages, each holding [held] messages.
Future<(AccountHelper, FakeHelper)> _slack(Directory dir, {int chats = 200, int held = 50, Object? Function(Map<String, Object?> r)? answer}) async {
  final (n, helper) = await _account(dir, slackService, answer: (r) => switch (r['op']) {
        'workspaces' => [_acme],
        'chats' => [
            for (var c = 0; c < chats; c++) {'id': 'T1-D$c', 'title': 'Person $c', 'group': false, 'team': 'T1', 'kind': 'dm', 'unread': 0, 'last': _t0 + c * 1000},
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

/// One new message into chat [c] of [_slack]'s, the [i]th that comes.
Map<String, Object?> _news(int c, int i, {String from = 'U9', String name = 'Nia', String text = 'One more line'}) =>
    _said('T1-D$c', '${1763300000 + i}.000001', text, from: from, name: name, ts: _t0 + 100000000 + i * 1000);

/// How many of the things handed out were made for it: each one once, however often it is handed out.
class _Made<T extends Object> {
  final _seen = HashSet<T>.identity();
  void take(Iterable<T> given) => _seen.addAll(given);
  int get count => _seen.length;
}

double _median(List<int> micros) {
  final sorted = [...micros]..sort();
  return sorted[sorted.length ~/ 2].toDouble();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => null);
    dir = Directory.systemTemp.createTempSync('perf-audit6-inboxcore');
  });
  tearDown(() {
    HumanCheck.instance = null;
    InboxAlerts.instance = null;
    InboxNetwork.holding = null;
    dir.deleteSync(recursive: true);
  });

  group('prof1: a chat read again', () {
    test('10 reads of a chat of 200 messages of which 40 quote another, nothing changed between', () async {
      final (n, helper) = await _account(dir, messengerService);
      addTearDown(n.dispose);
      for (var m = 0; m < 200; m++) {
        helper.event(_said('jo', 'm$m', 'Message $m', from: 'jo', name: 'Jo', ts: _t0 + m, quote: m % 5 == 4 ? {'id': 'm${m - 3}'} : null));
      }
      await settle();
      AccountHelper.debugMade = 0;
      AccountHelper.debugLooked = 0;
      final made = _Made<InboxMessage>();
      for (var i = 0; i < 10; i++) {
        made.take(n.shownMessages('jo'));
      }
      perf('prof1', 'messages made for 10 reads of a chat of 200, nothing changed between', AccountHelper.debugMade, 'messages');
      perf('prof1', 'kept messages looked at to find what the 40 quoting ones quote, for those 10 reads', AccountHelper.debugLooked, 'messages');
      expect(made.count, AccountHelper.debugMade);
      final list = n.shownMessages('jo');
      expect(list, hasLength(200));
      expect(list.where((m) => m.replyTo != null), hasLength(40));
      expect((list[4].replyTo, list[4].replySender), ('m1', 'Jo'));
      final micros = <int>[];
      for (var i = 0; i < 201; i++) {
        final w = Stopwatch()..start();
        n.shownMessages('jo');
        micros.add(w.elapsedMicroseconds);
      }
      perf('prof1', 'one read of that chat again (a noisy timing: the median of 201)', _median(micros), 'us');
    });

    test('50 recent chats of 100 messages read in turn 10 times, one message coming into one of them between rounds', () async {
      final (n, helper) = await _slack(dir, chats: 50, held: 100);
      addTearDown(n.dispose);
      AccountHelper.debugMade = 0;
      final kept = <String, int>{};
      var again = 0;
      for (var round = 0; round < 10; round++) {
        if (round > 0) {
          helper.event(_news(round, round));
          await settle();
        }
        for (var c = 0; c < 50; c++) {
          final list = n.shownMessages('T1-D$c');
          expect(list, hasLength(c >= 1 && c <= round ? 101 : 100));
          // A reader that keeps what it made of a chat until its stamp moves (lib/topics/chat_map_warmup.dart).
          final stamp = n.stampFor('T1-D$c');
          if (kept['T1-D$c'] != stamp) again++;
          kept['T1-D$c'] = stamp;
        }
      }
      perf('prof1', 'messages made for 10 rounds over 50 chats of 100, one message coming between rounds', AccountHelper.debugMade, 'messages');
      perf('prof1', 'of those 500 reads, the ones a reader that goes by stampFor makes its own work again for', again, 'reads');
    });

    test('Signal, WhatsApp and Matrix: 10 reads of a chat of 200 messages, nothing changed between', () async {
      final s = sig.FakeHelper()..linked = true;
      final signal = Signal(link: () async => s, folder: '${dir.path}/signal');
      final w = wa.FakeHelper()..linked = true;
      final whatsapp = WhatsApp(link: () async => w, folder: '${dir.path}/whatsapp');
      final x = mx.FakeHelper()
        ..status = mx.signedIn
        ..answer = (r) => r['op'] == 'rooms' ? [mx.dm()] : null;
      final matrix = Matrix(link: () async => x, folder: '${dir.path}/matrix');
      addTearDown(signal.dispose);
      addTearDown(whatsapp.dispose);
      addTearDown(matrix.dispose);
      for (final n in [signal, whatsapp, matrix]) {
        await n.start(AppState());
      }
      await settle();
      for (var m = 0; m < 200; m++) {
        s.event({'ev': 'message', 'chat': 'aci-jo', 'group': false, 'from': 'aci-jo', 'name': 'Jo', 'mine': false, 'ts': _t0 + m, 'text': 'Message $m', 'media': const <Object?>[]});
        w.event({'ev': 'message', 'chat': wa.jo, 'group': false, 'from': wa.jo, 'name': 'Jo', 'mine': false, 'id': 'M$m', 'ts': _t0 + m, 'text': 'Message $m', 'media': const <Object?>[]});
        x.event(mx.msg('!dm:matrix.org', '\$m$m', text: 'Message $m', ts: _t0 + m, replyTo: m % 5 == 4 ? '\$m${m - 3}' : null));
      }
      await settle();
      for (final (n, chat) in [(signal as InboxNetwork, 'aci-jo'), (whatsapp as InboxNetwork, wa.jo), (matrix as InboxNetwork, '!dm:matrix.org')]) {
        final made = _Made<InboxMessage>();
        for (var i = 0; i < 10; i++) {
          final list = n.shownMessages(chat);
          expect(list, hasLength(200));
          expect(list.last.text, 'Message 199');
          made.take(list);
        }
        perf('prof1', '${n.name}: messages made for 10 reads of a chat of 200, nothing changed between', made.count, 'messages');
      }
    });

    test('Signal and Matrix: 20 chats read in turn 10 times, a receipt for one of them between rounds', () async {
      final s = sig.FakeHelper()..linked = true;
      final signal = Signal(link: () async => s, folder: '${dir.path}/signal');
      final x = mx.FakeHelper()
        ..status = mx.signedIn
        ..answer = (r) => r['op'] == 'rooms' ? [for (var c = 0; c < 20; c++) {...mx.dm(), 'id': '!r$c:s'}] : null;
      final matrix = Matrix(link: () async => x, folder: '${dir.path}/matrix');
      addTearDown(signal.dispose);
      addTearDown(matrix.dispose);
      for (final n in [signal, matrix]) {
        await n.start(AppState());
      }
      await settle();
      for (var c = 0; c < 20; c++) {
        for (var m = 0; m < 50; m++) {
          s.event({'ev': 'message', 'chat': 'aci-$c', 'group': false, 'from': '', 'mine': true, 'ts': _t0 + c * 1000 + m, 'text': 'Message $m', 'media': const <Object?>[]});
          x.event(mx.msg('!r$c:s', '\$$c-$m', from: mx.me, text: 'Message $m', ts: _t0 + c * 1000 + m));
        }
      }
      await settle();
      for (final (n, chat, receipt) in [
        (signal as InboxNetwork, (int c) => 'aci-$c', (int c) => s.event({'ev': 'receipt', 'from': 'aci-$c', 'kind': 'read', 'ts': [_t0 + c * 1000 + 49]})),
        (matrix as InboxNetwork, (int c) => '!r$c:s', (int c) => x.event({'ev': 'receipt', 'room': '!r$c:s', 'id': '\$$c-49', 'from': '@jo:matrix.org'})),
      ]) {
        final made = _Made<InboxMessage>();
        for (var round = 0; round < 10; round++) {
          if (round > 0) {
            receipt(round);
            await settle();
          }
          for (var c = 0; c < 20; c++) {
            final list = n.shownMessages(chat(c));
            expect(list, hasLength(50));
            made.take(list);
          }
        }
        perf('prof1', '${n.name}: messages made for 10 rounds over 20 chats of 50, a receipt for one chat between rounds', made.count, 'messages');
      }
    });
  });

  // What is shown is read just before each change, so anything kept from that reading would be seen, and again as soon
  // as the change is there: inside the notification, and where nothing is told, at once after it.
  group('prof1: what is shown follows each kind of change', () {
    test('words: one comes, is edited, its cards change, one is taken away there and one here', () async {
      final (n, helper) = await _slack(dir, chats: 3, held: 3);
      addTearDown(n.dispose);
      final inside = <String>[];
      n.addListener(() => inside.add('${n.messagesOf('T1-D1').lastOrNull?.text}'));
      List<String> words([String chat = 'T1-D1']) => [for (final m in n.messagesOf(chat)) m.text];
      expect(words(), hasLength(3));
      helper.event(_news(1, 1, text: 'Hello'));
      await settle();
      expect(words().last, 'Hello');
      expect(inside, ['Hello'], reason: 'there already as the listeners are told');
      helper.event({'ev': 'edited', 'chat': 'T1-D1', 'target': '1763300001.000001', 'text': 'Hello there'});
      await settle();
      final m = n.messagesOf('T1-D1').last;
      expect((m.text, m.edited), ('Hello there', true));
      expect(inside.last, 'Hello there');
      expect(n.chatById('T1-D1')!.snippet, 'Hello there');
      expect(m.cards, isEmpty);
      helper.event({'ev': 'cards', 'chat': 'T1-D1', 'target': '1763300001.000001', 'cards': [{'title': 'Alert', 'text': 'Resolved'}]});
      await settle();
      expect(n.messagesOf('T1-D1').last.cards.single.title, 'Alert');
      helper.event({'ev': 'deleted', 'chat': 'T1-D1', 'target': '1763300001.000001'});
      await settle();
      expect(words(), hasLength(3));
      expect(inside.last, isNot('Hello there'));
      await n.deleteMessage('T1-D1', n.messagesOf('T1-D1').last.id);
      expect(words(), hasLength(2));
      expect(words('T1-D2'), hasLength(3), reason: 'another chat\'s are its own');
      await n.deleteChat('T1-D2');
      expect(words('T1-D2'), isEmpty);
    });

    test('names: learned with a message in another chat, by an event, from a search, a member list and on hover', () async {
      final (n, helper) = await _slack(dir, chats: 4, held: 1, answer: (r) => switch (r['op']) {
            'search' => {'messages': [{'chat': 'T1-D3', 'id': '1.1', 'from': 'U71', 'name': 'Found Name', 'ts': _t0, 'text': 'x'}]},
            'people' => [{'id': 'U72', 'name': 'Listed Name'}],
            'who' => {'id': r['who'], 'name': 'Hovered Name'},
            _ => null,
          });
      addTearDown(n.dispose);
      String sender(String chat) => n.messagesOf(chat).last.sender;
      // Said with no name, in a chat of its own; then named elsewhere.
      helper.event(_news(1, 1, from: 'U70', name: ''));
      await settle();
      expect(sender('T1-D1'), '');
      helper.event(_news(2, 2, from: 'U70', name: 'Told Elsewhere'));
      await settle();
      expect(sender('T1-D1'), 'Told Elsewhere');
      helper.event({'ev': 'name', 'id': 'U70', 'name': 'New Name'});
      await settle();
      expect((sender('T1-D1'), sender('T1-D2')), ('New Name', 'New Name'));
      // Found by a search, which tells nobody.
      helper.event(_news(1, 3, from: 'U71', name: ''));
      await settle();
      expect(sender('T1-D1'), '');
      await n.search('T1', 'x');
      expect(sender('T1-D1'), 'Found Name');
      // In a list of members, which tells nobody either.
      helper.event(_news(1, 4, from: 'U72', name: ''));
      await settle();
      expect(sender('T1-D1'), '');
      await n.members('T1');
      expect(sender('T1-D1'), 'Listed Name');
      // And asked for as its reaction is pointed at.
      helper.event(_news(1, 5, from: 'U73', name: ''));
      helper.event({'ev': 'reaction', 'chat': 'T1-D1', 'target': '1763300005.000001', 'from': 'U73', 'emoji': '👍'});
      await settle();
      expect(sender('T1-D1'), '');
      expect(await n.messagesOf('T1-D1').last.reactions.single.loadNames!(), ['Hovered Name']);
      expect(sender('T1-D1'), 'Hovered Name');
    });

    test('a person\'s name and picture on their row, learned from a list that tells nobody', () async {
      final (n, _) = await _account(dir, discordService, answer: (r) => switch (r['op']) {
            'chats' => [{'id': '55', 'members': [{'id': 'U8'}], 'group': false, 'last': _t0}],
            'channel_members' => {'members': [{'id': 'U8', 'name': 'Ana', 'avatar': '/tmp/ana.png'}]},
            _ => null,
          });
      addTearDown(n.dispose);
      expect(n.chats.single.title, 'Discord chat');
      expect(n.chatById('55')!.avatar, isNull);
      await n.channelMembers('55');
      expect((n.chats.single.title, n.chats.single.avatar), ('Ana', '/tmp/ana.png'));
      expect(n.chatById('55')!.title, 'Ana');
    });

    test('reactions put on and taken off', () async {
      final (n, helper) = await _slack(dir, chats: 2, held: 0);
      addTearDown(n.dispose);
      helper.event(_news(1, 1));
      await settle();
      List<(String, int, bool)> on() => [for (final r in n.messagesOf('T1-D1').single.reactions) (r.emoji, r.count, r.mine)];
      expect(on(), isEmpty);
      final id = n.messagesOf('T1-D1').single.id;
      helper.event({'ev': 'reaction', 'chat': 'T1-D1', 'target': id, 'from': 'U5', 'emoji': '👍'});
      await settle();
      expect(on(), [('👍', 1, false)]);
      await n.react('T1-D1', id, '👍');
      expect(on(), [('👍', 2, true)]);
      await n.react('T1-D1', id, '👍', remove: true);
      expect(on(), [('👍', 1, false)]);
      helper.event({'ev': 'reaction', 'chat': 'T1-D1', 'target': id, 'from': 'U5', 'emoji': '👍', 'remove': true});
      await settle();
      expect(on(), isEmpty);
    });

    test('quotes: the message quoted comes later, is edited, and is taken away', () async {
      final (n, helper) = await _account(dir, messengerService);
      addTearDown(n.dispose);
      helper.event(_said('jo', 'm2', 'Yes', from: 'jo', name: 'Jo', ts: _t0 + 2, quote: {'id': 'm1'}));
      await settle();
      (String?, String?) quoted() => (n.messagesOf('jo').last.replyText, n.messagesOf('jo').last.replySender);
      expect(quoted(), (null, null));
      helper.event(_said('jo', 'm1', 'Shall we?', from: 'sam', name: 'Sam', ts: _t0 + 1));
      await settle();
      expect(quoted(), ('Shall we?', 'Sam'));
      helper.event({'ev': 'edited', 'chat': 'jo', 'target': 'm1', 'text': 'Shall we go?'});
      await settle();
      expect(quoted(), ('Shall we go?', 'Sam'));
      helper.event({'ev': 'name', 'id': 'sam', 'name': 'Samuel'});
      await settle();
      expect(quoted(), ('Shall we go?', 'Samuel'));
      helper.event({'ev': 'deleted', 'chat': 'jo', 'target': 'm1'});
      await settle();
      expect(quoted(), (null, null));
    });

    test('sending: there at once, then sent under the service\'s id; refused; and one said back before its answer', () async {
      final (n, helper) = await _slack(dir, chats: 2, held: 1);
      addTearDown(n.dispose);
      (String, String) last() => (n.messagesOf('T1-D1').last.text, n.messagesOf('T1-D1').last.state);
      final inside = <String>[];
      n.addListener(() => inside.add(n.messagesOf('T1-D1').last.state));
      helper.answer = (r) => r['op'] == 'send' ? {'id': '1763400000.000001', 'ts': _t0 + 200000000} : null;
      final sent = n.send('T1-D1', 'On my way');
      expect(last(), ('On my way', 'sending'));
      expect(n.chatById('T1-D1')!.snippet, 'On my way');
      await sent;
      expect(last(), ('On my way', 'sent'));
      expect(n.messagesOf('T1-D1').last.id, '1763400000.000001');
      expect(inside, ['sending', 'sent']);
      helper.answer = (r) => throw StateError('refused');
      final refused = n.send('T1-D1', 'No use');
      expect(last(), ('No use', 'sending'));
      await refused;
      expect(last(), ('No use', 'failed'));
      // Said back by the service before the send is answered: the one row, whichever comes first.
      helper.answer = (r) {
        if (r['op'] != 'send') return null;
        helper.event(_said('T1-D1', '1763500000.000001', 'Echoed', from: 'U1', name: 'Matt', mine: true, ts: _t0 + 300000000));
        return {'id': '1763500000.000001', 'ts': _t0 + 300000000};
      };
      final echoed = n.send('T1-D1', 'Echoed');
      expect(last(), ('Echoed', 'sending'));
      await echoed;
      expect(n.messagesOf('T1-D1').where((m) => m.text == 'Echoed'), hasLength(1));
      expect(n.messagesOf('T1-D1').singleWhere((m) => m.text == 'Echoed').state, 'sent');
    });

    test('files: sent one after another, each there as it goes; one found here, one brought down', () async {
      final (n, helper) = await _slack(dir, chats: 2, held: 0, answer: (r) => r['op'] == 'send_media' ? {'id': '${r['name']}', 'ts': _t0 + 5000} : null);
      addTearDown(n.dispose);
      final a = File('${dir.path}/a.png')..writeAsBytesSync([1]), b = File('${dir.path}/b.png')..writeAsBytesSync([2]);
      final counts = <int>[];
      // Before each file goes: how many are shown, though nobody has been told yet.
      await n.sendFiles('T1-D1', [a.path, b.path], verify: () => counts.add(n.messagesOf('T1-D1').length));
      expect(counts, [0, 1], reason: 'the first is there while the second is still to go');
      expect([for (final m in n.messagesOf('T1-D1')) m.media.single.path], everyElement(isNotNull));
      // One found on this device tells nobody; one brought down does.
      InboxMedia media() => n.messagesOf('T1-D1').last.media.single;
      helper.event(_said('T1-D1', '1763300000.000009', '', ts: _t0 + 9000, media: [{'pointer': {'url': 'u1'}, 'mime': 'image/png', 'name': 'p.png'}]));
      await settle();
      expect(media().path, isNull);
      final here = File('${dir.path}/files/${media().fileId}.png')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync([3]);
      expect(await n.fileOf(media().fileId), here.path);
      expect(media().path, here.path);
      helper.event(_said('T1-D1', '1763300001.000009', '', ts: _t0 + 9001, media: [{'pointer': {'url': 'u2'}, 'mime': 'image/png', 'name': 'q.png'}]));
      await settle();
      expect(media().path, isNull);
      final path = await n.fileOf(media().fileId);
      expect(path, isNotNull);
      expect(media().path, path);
    });

    test('counts: a message in, read here and there, a reply in a thread read, and a mute that runs out', () async {
      final (n, helper) = await _slack(dir, chats: 3, held: 1);
      addTearDown(n.dispose);
      int unread([int c = 1]) => n.chats.singleWhere((x) => x.id == 'T1-D$c').unread;
      expect(unread(), 0);
      helper.event(_news(1, 1));
      await settle();
      expect((unread(), n.chatById('T1-D1')!.unread, unread(2)), (1, 1, 0));
      await n.markRead('T1-D1');
      expect((unread(), n.chatById('T1-D1')!.unread), (0, 0));
      helper.event(_news(1, 2));
      await settle();
      expect(unread(), 1);
      helper.event({'ev': 'receipt', 'chat': 'T1-D1', 'from': 'U1', 'id': '1763300002.000001', 'kind': 'read'});
      await settle();
      expect(unread(), 0);
      helper.event({..._news(1, 3), 'thread': '1763300002.000001'});
      await settle();
      expect((unread(), n.messagesOf('T1-D1').last.unreadReply), (1, true));
      await n.readThread('T1-D1', '1763300002.000001', '1763300003.000001');
      expect((unread(), n.messagesOf('T1-D1').last.unreadReply), (0, false));
      // Muted for a moment: nothing is told as it ends.
      helper.event({'ev': 'chat', 'id': 'T1-D2', 'team': 'T1', 'kind': 'dm', 'muted': true, 'muted_until': DateTime.now().millisecondsSinceEpoch + 400});
      await settle();
      expect((n.chatById('T1-D2')!.muted, n.chats.singleWhere((c) => c.id == 'T1-D2').muted), (true, true));
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect((n.chatById('T1-D2')!.muted, n.chats.singleWhere((c) => c.id == 'T1-D2').muted), (false, false));
    });

    test('a page of older messages, a workspace that ends, and signing out', () async {
      final (n, helper) = await _slack(dir, chats: 2, held: 1, answer: (r) => r['op'] == 'history'
          ? {'messages': [for (var i = 0; i < 5; i++) {'id': '1763100000.00000$i', 'from': 'U9', 'name': 'Nia', 'mine': false, 'ts': _t0 - 100000 + i, 'text': 'Older $i'}], 'more': false}
          : null);
      addTearDown(n.dispose);
      expect(n.messagesOf('T1-D1'), hasLength(1));
      expect(n.shownChats, hasLength(2));
      await n.load('T1-D1', older: true);
      expect([for (final m in n.messagesOf('T1-D1')) m.text.split(' ').first], ['Older', 'Older', 'Older', 'Older', 'Older', 'Message']);
      helper.event({'ev': 'unlinked', 'error': 'Signed out there'});
      await settle();
      expect(n.messagesOf('T1-D1'), hasLength(6), reason: 'kept to be read');
      await n.signOut();
      expect(n.messagesOf('T1-D1'), isEmpty);
      expect(n.chats, isEmpty);
      expect(n.chatById('T1-D1'), isNull);
    });

    test('Signal: names learned in silence, a receipt, an edit, a file, a deletion', () async {
      final helper = sig.FakeHelper()..linked = true;
      helper.answer = (r) => switch (r['op']) {
            'who' when r['profile'] == true => {'aci': r['aci'], 'name': 'Profiled'},
            'group_info' => {'id': 'g1', 'title': 'Crew'},
            'send' => {'ts': _t0 + 900000},
            _ => null,
          };
      final n = Signal(link: () async => helper, folder: dir.path);
      addTearDown(n.dispose);
      await n.start(AppState());
      await settle();
      Map<String, Object?> said(String chat, int ts, String text, {String from = 'aci-jo', bool group = false, List<Object?> media = const [], bool mine = false}) =>
          {'ev': 'message', 'chat': chat, 'group': group, 'from': from, 'mine': mine, 'ts': ts, 'text': text, 'media': media};
      helper.event(said('g1', _t0, 'Hi all', group: true));
      helper.event(said('aci-jo', _t0 + 1, 'Hi'));
      await settle();
      expect((n.messagesOf('g1').single.sender, n.chatById('g1')!.title, n.chatById('aci-jo')!.title), ('', 'Signal group', 'Signal contact'));
      await n.profileOf(user: 'aci-jo');
      expect((n.messagesOf('g1').single.sender, n.chatById('aci-jo')!.title, n.chats.first.title), ('Profiled', 'Profiled', 'Profiled'));
      await n.groupDetails('g1');
      expect((n.chatById('g1')!.title, n.chats.last.title), ('Crew', 'Crew'));
      // The same message said again tells nobody, though it names its sender.
      helper.event({...said('g1', _t0, 'Hi all', group: true), 'name': 'Jo Park'});
      await settle();
      expect(n.messagesOf('g1').single.sender, 'Jo Park');
      helper.event({'ev': 'edited', 'chat': 'aci-jo', 'target_ts': _t0 + 1, 'text': 'Hello'});
      await settle();
      expect((n.messagesOf('aci-jo').single.text, n.messagesOf('aci-jo').single.original, n.chatById('aci-jo')!.snippet), ('Hello', 'Hi', 'Hello'));
      final going = n.send('aci-jo', 'On my way');
      expect(n.messagesOf('aci-jo').last.state, 'sending');
      // Read there before the send was answered.
      final ts = int.parse(n.messagesOf('aci-jo').last.id);
      helper.event({'ev': 'receipt', 'from': 'aci-jo', 'kind': 'read', 'ts': [ts]});
      await going;
      expect((n.messagesOf('aci-jo').last.state, n.messagesOf('aci-jo').last.id), ('sent', '${_t0 + 900000}'));
      helper.event(said('aci-jo', _t0 + 950000, '', media: [{'pointer': {'key': 'k1'}, 'mime': 'image/png', 'name': 'p.png'}]));
      await settle();
      InboxMedia media() => n.messagesOf('aci-jo').last.media.single;
      expect(media().path, isNull);
      final here = File('${dir.path}/files/${media().fileId}.png')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync([3]);
      await n.fileOf(media().fileId);
      expect(media().path, here.path);
      helper.event({'ev': 'deleted', 'chat': 'aci-jo', 'target_ts': _t0 + 950000});
      await settle();
      expect(n.messagesOf('aci-jo').last.text, 'On my way');
      await n.deleteChat('aci-jo');
      expect((n.messagesOf('aci-jo').length, n.chatById('aci-jo')), (0, null));
      await n.signOut();
      expect((n.messagesOf('g1').length, n.chats.length), (0, 0));
    });

    test('WhatsApp: history, names, an edit, a reaction, a file, a deletion', () async {
      final helper = wa.FakeHelper()..linked = true;
      helper.answer = (r) => switch (r['op']) {
            'group_info' => {'id': wa.crew, 'title': 'Weekend crew'},
            'send' => {'id': 'OUT1', 'ts': _t0 + 900000},
            _ => null,
          };
      final n = WhatsApp(link: () async => helper, folder: dir.path);
      addTearDown(n.dispose);
      await n.start(AppState());
      await wa.drain();
      Map<String, Object?> said(String chat, String id, String text, {String from = wa.jo, String? name, int ts = _t0, List<Object?> media = const []}) =>
          {'ev': 'message', 'chat': chat, 'group': chat == wa.crew, 'id': id, 'from': from, 'name': ?name, 'mine': false, 'ts': ts, 'text': text, 'media': media};
      helper.event(said(wa.crew, 'G1', 'Tent is packed'));
      await wa.drain();
      expect((n.messagesOf(wa.crew).single.sender, n.chatById(wa.crew)!.title), ('+15550100', 'WhatsApp group'));
      // A person's own chat comes with their name, which the group shows too.
      helper.event({'ev': 'history', 'chat': wa.jo, 'group': false, 'name': 'Jo Park', 'unread': 1, 'last': _t0 + 5, 'messages': [{...said(wa.jo, 'H1', 'Hi', ts: _t0 + 5)}..remove('ev')]});
      await wa.drain();
      expect((n.messagesOf(wa.crew).single.sender, n.messagesOf(wa.jo).single.text, n.chatById(wa.jo)!.unread), ('Jo Park', 'Hi', 1));
      await n.groupDetails(wa.crew);
      expect(n.chatById(wa.crew)!.title, 'Weekend crew');
      helper.event({'ev': 'edited', 'chat': wa.jo, 'target_id': 'H1', 'text': 'Hello'});
      await wa.drain();
      expect((n.messagesOf(wa.jo).single.text, n.chatById(wa.jo)!.snippet), ('Hello', 'Hello'));
      helper.event({'ev': 'reaction', 'chat': wa.jo, 'target_id': 'H1', 'from': wa.jo, 'emoji': '❤️'});
      await wa.drain();
      expect(n.messagesOf(wa.jo).single.reactions.single.emoji, '❤️');
      await n.markRead(wa.jo);
      expect(n.chatById(wa.jo)!.unread, 0);
      final going = n.send(wa.jo, 'On my way');
      expect(n.messagesOf(wa.jo).last.state, 'sending');
      await going;
      expect((n.messagesOf(wa.jo).last.state, n.messagesOf(wa.jo).last.id), ('sent', 'OUT1'));
      helper.event(said(wa.jo, 'P1', '', ts: _t0 + 950000, media: [{'pointer': {'kind': 'image'}, 'mime': 'image/png', 'name': ''}]));
      await wa.drain();
      InboxMedia media() => n.messagesOf(wa.jo).last.media.single;
      expect(media().path, isNull);
      final here = File('${dir.path}/files/${media().fileId}.png')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync([3]);
      await n.fileOf(media().fileId);
      expect(media().path, here.path);
      helper.event({'ev': 'deleted', 'chat': wa.jo, 'target_id': 'P1'});
      await wa.drain();
      expect(n.messagesOf(wa.jo).last.text, 'On my way');
      await n.deleteChat(wa.jo);
      expect((n.messagesOf(wa.jo).length, n.chatById(wa.jo)), (0, null));
    });

    test('Matrix: a room renamed, a reply\'s quote, an edit, a reaction, a file, a deletion', () async {
      final helper = mx.FakeHelper()
        ..status = mx.signedIn
        ..answer = (r) => switch (r['op']) {
              'rooms' => [mx.group(), mx.dm()],
              'send' => {'id': r'$out1'},
              _ => null,
            };
      final n = Matrix(link: () async => helper, folder: dir.path);
      addTearDown(n.dispose);
      await n.start(AppState());
      await mx.settle();
      const room = '!dm:matrix.org';
      expect(n.messagesOf(room), isEmpty);
      helper.event(mx.msg(room, r'$2', text: 'Yes', ts: _t0 + 2, replyTo: r'$1'));
      await mx.settle();
      expect((n.messagesOf(room).single.replyText, n.messagesOf(room).single.replySender), (null, null));
      helper.event(mx.msg(room, r'$1', text: 'Shall we?', ts: _t0 + 1));
      await mx.settle();
      expect((n.messagesOf(room).last.replyText, n.messagesOf(room).last.replySender), ('Shall we?', 'Jo Park'));
      helper.event({...mx.msg(room, r'$3', text: 'Shall we go?', ts: _t0 + 3), 'replaces': r'$1'});
      await mx.settle();
      expect((n.messagesOf(room).first.text, n.messagesOf(room).last.replyText), ('Shall we go?', 'Shall we go?'));
      helper.event({'ev': 'reaction', 'room': room, 'id': r'$r1', 'target': r'$1', 'from': '@jo:matrix.org', 'emoji': '👍'});
      await mx.settle();
      expect(n.messagesOf(room).first.reactions.single.emoji, '👍');
      helper.event({'ev': 'redacted', 'room': room, 'target': r'$r1'});
      await mx.settle();
      expect(n.messagesOf(room).first.reactions, isEmpty);
      expect(n.chatById(room)!.title, 'Jo Park');
      helper.event({'ev': 'room', ...mx.dm(unread: 4), 'title': 'Jo at work'});
      await mx.settle();
      expect((n.chatById(room)!.title, n.chats.firstWhere((c) => c.id == room).unread), ('Jo at work', 4));
      await n.markRead(room);
      expect(n.chatById(room)!.unread, 0);
      final going = n.send(room, 'On my way');
      expect(n.messagesOf(room).last.state, 'sending');
      await going;
      expect((n.messagesOf(room).last.state, n.messagesOf(room).last.id), ('sent', r'$out1'));
      helper.event(mx.msg(room, r'$p', text: '', ts: DateTime.now().millisecondsSinceEpoch + 60000, media: [{'mxc': 'mxc://s/a', 'mime': 'image/png', 'name': 'p.png'}]));
      await mx.settle();
      InboxMedia media() => n.messagesOf(room).last.media.single;
      expect(media().path, isNull);
      final here = File('${dir.path}/files/${media().fileId}.png')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync([3]);
      await n.fileOf(media().fileId);
      expect(media().path, here.path);
      helper.event({'ev': 'redacted', 'room': room, 'target': r'$p'});
      await mx.settle();
      expect(n.messagesOf(room).last.text, 'On my way');
      helper.event({'ev': 'room_gone', 'room': room});
      await mx.settle();
      expect((n.messagesOf(room).length, n.chatById(room), n.chats.length), (0, null, 1));
    });
  });

  group('prof2, prof3, prof4: what an event costs the ones who watch a network', () {
    /// The Human check guarding Slack, with everyone there now known, and the alerts, both watching [n] as in the app.
    (HumanCheck, InboxAlerts) watching(AccountHelper n, {List<InboxAlert>? told}) {
      final kept = <String, String>{};
      final check = HumanCheck(choices: () => const HumanCheckChoices(networks: {'slack'}), read: (k) => kept[k] ?? '', write: (k, v) => kept[k] = v);
      HumanCheck.instance = check;
      final inbox = Inbox.of([n]);
      check.watch(inbox);
      final alerts = InboxAlerts(notify: (a) => told?.add(a), cancel: (_) {}, keepAlive: (_) {}, inFront: () => false)..watch(inbox);
      return (check, alerts);
    }

    test('100 messages into a network of 200 chats, guarded, nobody new', () async {
      final (n, helper) = await _slack(dir, held: 2);
      addTearDown(n.dispose);
      watching(n);
      HumanCheck.debugVisited = 0;
      AccountHelper.debugChatRows = 0;
      for (var i = 0; i < 100; i++) {
        helper.event(_news(i, i));
        await settle();
      }
      perf('prof2', 'chats the Human check goes over for 100 messages into a network of 200 chats, nobody new', HumanCheck.debugVisited, 'chats');
      perf('prof3', 'chat rows made for those 100 messages, the Human check and the alerts watching', AccountHelper.debugChatRows, 'rows');
      expect(n.shownChats, hasLength(200));
      expect(n.shownChats.where((c) => c.unread == 1), hasLength(100));
    });

    test('200 chats said again one after another, as a workspace\'s helper does each time it connects', () async {
      final (n, helper) = await _slack(dir, held: 2);
      addTearDown(n.dispose);
      for (var m = 0; m < 98; m++) {
        helper.event(_said('T1-D7', '1763200900.${m.toString().padLeft(6, '0')}', 'Message $m', from: 'U1', name: 'Matt', mine: true, ts: _t0 + 900000 + m));
      }
      await settle();
      watching(n);
      // And the one chat that is open, drawn again each time it is told.
      void draw() => expect(n.shownMessages('T1-D7'), hasLength(100));
      final open = n.changesFor('T1-D7')..addListener(draw);
      addTearDown(() => open.removeListener(draw));
      AccountHelper.debugChatRows = 0;
      AccountHelper.debugMade = 0;
      for (var c = 0; c < 200; c++) {
        helper.event({'ev': 'chat', 'id': 'T1-D$c', 'title': 'Person $c', 'group': false, 'team': 'T1', 'kind': 'dm', 'unread': 0, 'last': _t0 + 1000000 + c});
      }
      await settle();
      perf('prof3', 'chat rows made while 200 chats are said again one after another (connecting), the Human check and the alerts watching', AccountHelper.debugChatRows, 'rows');
      perf('prof1', 'messages made for the open chat of 100 meanwhile, drawn again at each of those 200 events', AccountHelper.debugMade, 'messages');
      expect(n.shownChats, hasLength(200));
      expect(n.shownChats.first.id, 'T1-D199');
    });

    test('someone new among 200 chats is held before anything is told of them, by whichever hears of them first', () async {
      final (n, helper) = await _slack(dir, held: 1);
      addTearDown(n.dispose);
      final told = <InboxAlert>[];
      final (check, _) = watching(n, told: told);
      // Told by a listener that came before the other two, too: what the list shows never has them.
      final seen = <bool>[];
      n.addListener(() => seen.add(n.shownChats.any((c) => c.id == 'T1-DNEW')));
      final soon = DateTime.now().millisecondsSinceEpoch + 60000;
      helper.event(_said('T1-DNEW', '1963200000.000001', 'WHat are you doing tonight?', from: 'U66', name: 'Bot', ts: soon, more: {'team': 'T1'}));
      await settle();
      // Not yet said by the helper as a direct message, so nothing is done of its own accord.
      expect(check.held(n), isEmpty);
      helper.event({'ev': 'chat', 'id': 'T1-DNEW2', 'title': 'New One', 'group': false, 'team': 'T1', 'kind': 'dm', 'unread': 1, 'last': soon, 'snippet': 'Hi there'});
      await settle();
      expect(check.held(n), {'T1-DNEW2'});
      expect(n.shownChats.any((c) => c.id == 'T1-DNEW2'), isFalse);
      expect(told.where((a) => a.title == 'New One'), isEmpty);
      expect(seen, isNotEmpty);
    });

    test('10 readings of the list and of an open chat\'s row, nothing changed between', () async {
      final (n, _) = await _slack(dir, held: 2);
      addTearDown(n.dispose);
      AccountHelper.debugChatRows = 0;
      for (var i = 0; i < 10; i++) {
        expect(n.chats, hasLength(200));
        expect(n.chatById('T1-D7')!.title, 'Person 7');
      }
      perf('prof3', 'chat rows made for 10 readings of a list of 200 chats and of one chat\'s row, nothing changed between', AccountHelper.debugChatRows, 'rows');

      final s = sig.FakeHelper()..linked = true;
      final signal = Signal(link: () async => s, folder: '${dir.path}/signal');
      final w = wa.FakeHelper()..linked = true;
      final whatsapp = WhatsApp(link: () async => w, folder: '${dir.path}/whatsapp');
      final x = mx.FakeHelper()
        ..status = mx.signedIn
        ..answer = (r) => r['op'] == 'rooms' ? [for (var c = 0; c < 50; c++) {...mx.dm(ts: _t0 + c), 'id': '!r$c:s'}] : null;
      final matrix = Matrix(link: () async => x, folder: '${dir.path}/matrix');
      addTearDown(signal.dispose);
      addTearDown(whatsapp.dispose);
      addTearDown(matrix.dispose);
      for (final net in [signal, whatsapp, matrix]) {
        await net.start(AppState());
      }
      await settle();
      for (var c = 0; c < 50; c++) {
        s.event({'ev': 'message', 'chat': 'aci-$c', 'group': false, 'from': 'aci-$c', 'name': 'Jo', 'mine': false, 'ts': _t0 + c, 'text': 'Hi', 'media': const <Object?>[]});
        w.event({'ev': 'message', 'chat': '1555$c@s.whatsapp.net', 'group': false, 'from': '1555$c@s.whatsapp.net', 'name': 'Jo', 'mine': false, 'id': 'M$c', 'ts': _t0 + c, 'text': 'Hi', 'media': const <Object?>[]});
      }
      await settle();
      for (final net in <InboxNetwork>[signal, whatsapp, matrix]) {
        final made = _Made<InboxChat>();
        for (var i = 0; i < 10; i++) {
          final list = net.chats;
          expect(list, hasLength(50));
          expect(list.first.date.isAfter(list.last.date), isTrue);
          made.take(list);
        }
        perf('prof3', '${net.name}: chat rows made for 10 readings of a list of 50 chats, nothing changed between', made.count, 'rows');
      }
    });

    test('one look by the alerts at 200 chats', () async {
      final (n, _) = await _slack(dir, held: 2);
      addTearDown(n.dispose);
      final (_, alerts) = watching(n);
      final inbox = Inbox.of([n]);
      final micros = <int>[];
      for (var i = 0; i < 501; i++) {
        final w = Stopwatch()..start();
        alerts.check(n, inbox);
        micros.add(w.elapsedMicroseconds);
      }
      perf('prof4', 'one look by the alerts at 200 chats with no news, the Human check\'s included (a noisy timing: the median of 501)', _median(micros), 'us');
    });
  });
}
