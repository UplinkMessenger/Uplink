// A loaded machine takes its time over 200 chats; a test cut short would go on counting under the ones after it.
@Timeout(Duration(minutes: 10))
library;

import 'dart:async' show FutureOr, unawaited;
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart' show listEquals;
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
import 'package:ghost_messaging/plugins/workspace_access.dart' show WorkspaceRef, WorkspaceVault;

import 'human_check_test.dart' show GateNet;
import 'inbox_account_helper_test.dart' show FakeHelper, settle;
import 'inbox_matrix_test.dart' as mx;
import 'inbox_signal_test.dart' as sig;
import 'inbox_whatsapp_test.dart' as wa;

/// The sixth performance audit, batch "inboxcore" (lib/inbox): what reading a chat again costs when nothing in it
/// changed, what the Human check and the alerts go over at each event, and how many of the list's rows are made for it.
/// Each measurement prints `PERF|<finding>|<what>|<number>|<unit>`; a count is held to [most].
void perf(String finding, String what, num number, String unit, {int? most}) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
  if (most != null) expect(number, lessThanOrEqualTo(most), reason: what);
}

const _acme = {'id': 'T1', 'name': 'Acme', 'domain': 'acme', 'url': 'https://acme.slack.com/', 'me': 'U1', 'my_name': 'Matt', 'connected': true};
const _t0 = 1763200000000;

/// The adapters, with a way for a test to let go of what they keep: what they hand out next is made anew.
class _Account extends AccountHelper {
  _Account(super.service, {super.link, super.folder});
  void drop() => touch();
}

class _Signal extends Signal {
  _Signal({super.link, super.folder});
  void drop() => touch();
}

class _WhatsApp extends WhatsApp {
  _WhatsApp({super.link, super.folder});
  void drop() => touch();
}

class _Matrix extends Matrix {
  _Matrix({super.link, super.folder});
  void drop() => touch();
}

/// A message of an account helper's, as its `message` event says it.
Map<String, Object?> _said(String chat, String id, String text, {String from = 'U9', String name = 'Nia', bool mine = false, int? ts, Object? quote, List<Object?> media = const [], Map<String, Object?> more = const {}}) =>
    {'ev': 'message', 'chat': chat, 'group': false, 'id': id, 'from': from, 'name': name, 'mine': mine, 'ts': ts ?? _t0, 'text': text, 'media': media, 'quote': ?quote, ...more};

/// [service] signed in through a stand-in for its helper, with nothing in it yet.
Future<(_Account, FakeHelper)> _account(Directory dir, HelperService service, {Object? Function(Map<String, Object?> r)? answer}) async {
  final helper = FakeHelper()..linked = true;
  helper.answer = (r) => answer?.call(r);
  final n = _Account(service, link: () async => helper, folder: dir.path);
  await n.start(AppState());
  await settle();
  return (n, helper);
}

/// Slack signed in to one workspace with [chats] direct messages, each holding [held] messages.
Future<(_Account, FakeHelper)> _slack(Directory dir, {int chats = 200, int held = 50, Object? Function(Map<String, Object?> r)? answer}) async {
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

/// Everything the screens can read of a message, so nothing a change should show goes unseen.
String _all(InboxMessage m) => jsonEncode([
  m.id, m.localId, m.text, m.date.millisecondsSinceEpoch, m.mine, m.sender, m.senderId, m.state, m.replyTo, m.replyText, m.replySender, m.replyAuthor, //
  m.event, m.edited, m.versions, m.thread, m.replyCount, m.replyUsers, m.lastReply?.millisecondsSinceEpoch, m.broadcast, m.mentioned, m.unreadReply, m.pinned, m.cardsOnly, m.via,
  [for (final a in m.media) [a.kind, a.fileId, a.mime, a.path, a.name, a.size, a.width, a.height, a.duration, a.thumbId, a.thumbPath]],
  [for (final r in m.reactions) [r.emoji, r.count, r.mine]],
  [for (final x in m.mentions) [x.start, x.length, x.user]],
  [for (final c in m.cards) [c.title, c.text]],
]);

/// The same of a chat's row in the list.
String _row(InboxChat c) => jsonEncode([c.id, c.title, c.date.millisecondsSinceEpoch, c.snippet, c.unread, c.group, c.avatar, c.lastFromMe, c.pinned, c.service, c.stranger, c.cold, c.flag, c.muted]);

typedef _Way = (String name, FutureOr<void> Function() go);

/// Reads [n]'s list and all of [chats] twice over at each [look]: as it kept them, and as it makes them anew once it has
/// let go of those ([drop]). The two must be alike at any moment: as its listeners are told, and between.
class _Looks {
  _Looks(this.n, this.drop, this.chats) {
    n.addListener(() => look('as its listeners are told'));
  }
  final InboxNetwork n;
  final void Function() drop;
  final List<String> chats;
  final _wrong = <String>[];
  var _doing = '';

  List<String> all() => [
    for (final c in n.chats) _row(c),
    for (final id in chats) ...[id, if (n.chatById(id) case final c?) _row(c), for (final m in n.messagesOf(id)) _all(m)],
  ];

  void look(String when) {
    final kept = all();
    drop();
    final now = all();
    if (listEquals(kept, now)) return;
    final i = [for (var i = 0; i < min(kept.length, now.length); i++) if (kept[i] != now[i]) i].firstOrNull ?? min(kept.length, now.length);
    _wrong.add('$_doing, $when:\nkept ${kept.elementAtOrNull(i)}\nnow  ${now.elementAtOrNull(i)}');
  }

  /// Looks at every turn until [done], the smallest ones too, letting timers and files have theirs in between.
  Future<void> until(String doing, bool Function(int turn) done) async {
    _doing = doing;
    var turn = 0;
    do {
      look('turn $turn');
      turn % 6 < 5 ? await Future<void>.value() : await Future<void>.delayed(Duration.zero);
    } while (!done(++turn));
    look('turn $turn');
    expect(_wrong, isEmpty);
  }

  Future<void> during(String doing, Future<void> going) {
    var over = false;
    unawaited(going.whenComplete(() => over = true));
    return until(doing, (_) => over);
  }
}

/// Lets [steps] of [ways] happen to [n], picked by [dice], and signs out of it, looking all the while ([_Looks]): twice
/// at what is done there and then, longer at what waits for its helper. Returns how often each way changed anything.
Future<Map<String, int>> _alike(InboxNetwork n, void Function() drop, Random dice, List<String> chats, List<_Way> ways, {int steps = 200}) async {
  final looks = _Looks(n, drop, chats);
  final moved = {for (final (name, _) in ways) name: 0};
  final going = <Future<void>>[];
  var was = looks.all().join();
  for (var i = 0; i < steps; i++) {
    final (name, go) = ways[dice.nextInt(ways.length)];
    looks._doing = 'step $i, $name';
    var turns = 1;
    try {
      final f = go();
      if (f is Future) {
        going.add(f.then((_) {}, onError: (_) {}));
        turns = 24;
      }
    } on StateError {
      // Refused there and then.
    }
    await looks.until('step $i, $name', (turn) => turn >= turns);
    final now = looks.all().join();
    if (now != was) moved[name] = moved[name]! + 1;
    was = now;
  }
  await Future.wait(going);
  await looks.during('signing out', n.signOut());
  expect(n.chats, isEmpty);
  return moved;
}

/// What can happen to an account helper's [chats] (the last a group): what its helper says, and what is done here.
List<_Way> _accountWays(_Account n, FakeHelper helper, Directory dir, Random dice, List<String> chats, {String? team, required String me}) {
  var made = 0;
  final asked = Random(dice.nextInt(1000000));
  var d = dice;
  bool one(int of) => d.nextInt(of) == 0;
  T of<T>(List<T> all) => all[d.nextInt(all.length)];
  String id(int k) => n.id == 'discord' ? '${176340000000 + k}' : '${1763400000 + k}.000001';
  String person() => of(const ['U5', 'U6', 'U7']);
  String name() => of(const ['', 'Ana', 'Ben', 'Cleo Ng']);
  String face() => '/tmp/${d.nextInt(3)}.png';
  String held(String c) => n.messagesOf(c).isEmpty ? 'none' : of(n.messagesOf(c)).id;
  Map<String, Object?> said([String? chat]) {
    final c = chat ?? of<String>(chats), mine = one(4), k = ++made;
    return {
      'chat': c, 'team': ?team, 'group': c == chats.last, 'id': id(k), 'from': mine ? me : person(), 'name': mine ? 'Matt' : name(), 'mine': mine,
      'ts': _t0 + 200000000 + k * 1000 - (one(4) ? 3500 : 0), 'text': one(6) ? '' : 'Words $k',
      'media': [if (one(4)) {'pointer': {'url': 'u$k'}, 'mime': of(const ['image/png', 'application/pdf']), 'name': 'f$k.png'}],
      if (one(3)) 'quote': {'id': held(c), if (one(2)) 'text': 'Quoted $k', if (one(2)) 'from': person(), if (one(3)) 'name': 'Someone'},
      if (one(3)) 'thread': held(c),
      if (one(4)) 'mentions': [me],
      if (one(5)) 'cards': [{'title': 'Card $k'}],
      if (one(5)) 'reactions': n.workspaceMessaging ? [{'from': person(), 'emoji': '👍'}] : {person(): '👍'},
    };
  }

  void say(String ev, Map<String, Object?> e) => helper.event({'ev': ev, ...e});
  Map<String, Object?> listed() => {'id': person(), 'name': name(), if (one(2)) 'avatar': face()};
  var named = listed();
  Object? answer(Map<String, Object?> r) {
    switch (r['op']) {
      case 'workspaces':
        return [if (team != null) {..._acme, 'id': team, 'me': one(4) ? 'U5' : me, 'muted': one(3)}];
      case 'send' || 'send_media':
        if (one(4)) throw StateError('Refused');
        final m = {...said('${r['to']}'), 'from': me, 'mine': true, 'text': r['text'], 'media': const <Object?>[]}..remove('quote')..remove('thread');
        // Said back by the service before the answer, now and then.
        if (r['op'] == 'send' && one(2)) say('message', m);
        return {'id': m['id'], 'ts': m['ts']};
      case 'history' || 'thread':
        return {'messages': [for (var i = 0; i < 3; i++) {...said('${r['chat'] ?? r['to']}'), 'thread': ?r['target'], 'ts': _t0 + made}], 'more': one(2)};
      case 'search':
        return {'messages': [said(), said()]};
      case 'people':
        return [listed()];
      case 'channel_members':
        return {'members': [listed()]};
      case 'who':
        return {...listed(), 'id': r['who']};
      case 'voice_channels':
        return [{'id': 'v1', 'name': 'Lounge', 'people': [listed()]}];
      case 'react' || 'edit' || 'delete':
        if (one(4)) throw StateError('Refused');
    }
    return null;
  }

  // Files are read and written between: what is asked when may differ from one run to the next, the steps may not.
  helper.answer = (r) {
    d = asked;
    try {
      return answer(r);
    } finally {
      d = dice;
    }
  };
  final sent = [for (final x in ['a.png', 'b.png']) (File('${dir.path}/$x')..writeAsBytesSync([1])).path];
  return [
    for (var i = 0; i < 4; i++) ('a message', () => say('message', said())),
    for (var i = 0; i < 2; i++) ('one said again, with more', () { final m = said(); say('message', {...m, 'id': held('${m['chat']}'), 'edited': one(2), 'pinned': one(2), 'replies': dice.nextInt(4), 'reply_users': [person()], 'last_reply': m['ts']}); }),
    ('edited there', () { final c = of(chats); say('edited', {'chat': c, 'target': held(c), 'text': 'Edited ${++made}'}); }),
    ('cards', () { final c = of(chats); say('cards', {'chat': c, 'target': held(c), 'cards': [if (one(2)) {'title': 'Card ${++made}'}]}); }),
    for (var i = 0; i < 2; i++) ('a reaction', () { final c = of(chats); say('reaction', {'chat': c, 'target': held(c), 'from': one(3) ? me : person(), 'emoji': of(const ['👍', '❤️']), if (one(3)) 'remove': true}); }),
    ('a receipt', () { final c = of(chats); say('receipt', {'chat': c, 'id': held(c), 'from': one(2) ? me : person(), 'kind': 'read', if (one(3)) 'thread': held(c), 'ts': _t0 + 300000000}); }),
    for (var i = 0; i < 2; i++) ('deleted there', () { final c = of(chats); say('deleted', {'chat': c, 'target': held(c)}); }),
    for (var i = 0; i < 2; i++)
      ('the chat said again', () => say('chat', {
        'id': of(chats), 'team': ?team, 'unread': dice.nextInt(3), 'last': _t0 + 200000000 + made * 1000, if (one(8)) 'title': 'Title ${dice.nextInt(3)}', if (one(3)) 'snippet': 'Line $made',
        'members': [{'id': person(), 'name': name()}], if (one(2)) 'avatar': face(), if (one(3)) 'muted': one(2), 'member': !one(6),
      })),
    ('a name', () => say('name', named = listed())),
    ('the same name again', () => say('name', named)),
    ('a renamed person', () => say('name', {'id': person(), 'name': 'Renamed ${++made}'})),
    ('a handle', () => say('name', {'id': one(2) ? person() : 'H${++made}', 'handle': '@h${dice.nextInt(3)}'})),
    ('a new author', () => say('message', {...said(), 'from': 'A${++made}', 'name': 'Author $made', 'mine': false})),
    ('a quote of someone nobody has named, then their name', () {
      say('message', {...said(), 'quote': {'id': 'none', 'from': 'Q${++made}', 'text': 'Quoted'}});
      say('name', {'id': 'Q$made', 'name': 'Quoted $made'});
    }),
    ('typing', () => say('typing', {'chat': of(chats), 'from': person()})),
    ('sent', () => n.send(of(chats), 'Sent ${++made}')),
    ('a reply', () { final c = of(chats); return n.reply(c, held(c), 'Reply ${++made}'); }),
    ('files sent', () => n.sendFiles(of(chats), sent, caption: one(2) ? 'Two' : '')),
    ('reacted', () { final c = of(chats); return n.react(c, held(c), '👍', remove: one(2)); }),
    ('read', () => n.markRead(of(chats))),
    ('edited here', () { final c = of(chats); return n.editMessage(c, held(c), 'Mine ${++made}'); }),
    ('deleted here', () { final c = of(chats); return n.deleteMessage(c, held(c), forEveryone: one(2)); }),
    ('more brought', () => n.load(of(chats), older: one(2))),
    ('on screen', () => n.watching = one(2) ? of(chats) : null),
    ('a file asked for', () => _asked(n, dir, dice, chats)),
    ('the chat deleted here', () => n.deleteChat(of(chats))),
    if (team != null) ...[
      // One a person or a plugin follows: everyone is told of what happens to it while it still happens.
      for (var i = 0; i < 2; i++)
        ('one followed', () {
          final c = of(chats), l = n.messagesOf(c);
          final ref = l.isEmpty ? null : WorkspaceRef.capture(n, c, message: of(l));
          if (ref != null) n.sources.save(WorkspaceVault.personal, ref, 'Followed', watch: true);
        }),
      ('left here', () => n.leave(of(chats))),
      ('the workspace switched off or on', () => n.setSynced(team, !one(4))),
      ('the workspace said again', () => say('workspaces', const {})),
      ('left', () => say('left', {'chat': of(chats)})),
      ('a search', () => n.search(team, 'x')),
      ('members listed', () => n.members(team)),
      ('a channel\'s members listed', () => n.channelMembers(of(chats))),
      ('a face asked for', () => n.requestFace(person(), chat: of(chats))),
      ('a thread opened', () { final c = of(chats); return n.loadThread(c, held(c)); }),
      ('a thread read', () { final c = of(chats); return n.readThread(c, held(c), held(c)); }),
      ('a reaction pointed at', () => Future.wait([for (final c in chats) for (final m in n.messagesOf(c)) for (final r in m.reactions) ?r.loadNames?.call()])),
      if (n.hasVoiceChannels) ...[
        ('the voice channels read', () => n.readVoiceChannels(team)),
        ('a face in a voice channel', () => say('voice_avatar', {'id': person(), 'avatar': face()})),
      ],
    ],
  ];
}

/// What can happen to Signal's [chats], the last a group.
List<_Way> _signalWays(_Signal n, sig.FakeHelper helper, Directory dir, Random dice, List<String> chats) {
  var made = 0;
  final asked = Random(dice.nextInt(1000000));
  var d = dice;
  bool one(int of) => d.nextInt(of) == 0;
  T of<T>(List<T> all) => all[d.nextInt(all.length)];
  String person() => of([chats.first, 'aci-kim', 'aci-lee']);
  String name() => of(const ['', 'Ana', 'Ben', 'Cleo Ng']);
  String held(String c) => n.messagesOf(c).isEmpty ? '1' : of(n.messagesOf(c)).id;
  Map<String, Object?> said() {
    final c = of(chats), mine = one(3), group = c == chats.last, k = ++made;
    return {
      'chat': c, 'group': group, 'from': mine ? '' : (group ? person() : c), 'name': name(), 'mine': mine, 'ts': _t0 + 200000000 + k * 1000 - (one(4) ? 3500 : 0),
      'text': one(6) ? '' : '\uFFFC words $k',
      'media': [if (one(4)) {'pointer': {'key': 'k$k'}, 'mime': 'image/png', 'name': 'f$k.png', 'size': 3}],
      if (one(3)) 'quote': {'ts': int.parse(held(c)), 'author': person(), 'text': 'Quoted $k'},
      if (one(3)) 'mentions': [{'start': 0, 'length': 1, 'aci': person()}],
    };
  }

  void say(String ev, Map<String, Object?> e) => helper.event({'ev': ev, ...e});
  Map<String, Object?> listed() => {'aci': person(), 'name': name(), if (one(2)) 'number': '+1555010${d.nextInt(9)}', if (one(2)) 'avatar': '/tmp/${d.nextInt(3)}.png'};
  var named = listed();
  Object? answer(Map<String, Object?> r) {
    switch (r['op']) {
      case 'send' || 'send_media':
        if (one(4)) throw StateError('Refused');
        return {'ts': _t0 + 200000000 + ++made * 1000};
      case 'who':
        return {...listed(), 'aci': r['aci']};
      case 'contacts':
        return [listed()];
      case 'groups':
        return [{'id': chats.last, 'title': 'Crew ${d.nextInt(3)}'}];
      case 'group_info':
        return {'id': r['to'], 'title': 'Crew ${d.nextInt(3)}', 'avatar': '/tmp/${d.nextInt(3)}.png'};
    }
    return null;
  }

  // Files are read and written between: what is asked when may differ from one run to the next, the steps may not.
  helper.answer = (r) {
    d = asked;
    try {
      return answer(r);
    } finally {
      d = dice;
    }
  };
  final sent = [for (final x in ['a.png', 'b.png']) (File('${dir.path}/$x')..writeAsBytesSync([1])).path];
  return [
    for (var i = 0; i < 4; i++) ('a message', () => say('message', said())),
    ('one said again, with a name', () { final c = of(chats); say('message', {...said(), 'chat': c, 'group': c == chats.last, 'ts': int.parse(held(c))}); }),
    ('edited there', () { final c = of(chats); say('edited', {'chat': c, 'target_ts': int.parse(held(c)), 'text': '\uFFFC edited ${++made}', if (one(2)) 'mentions': [{'start': 0, 'length': 1, 'aci': person()}]}); }),
    for (var i = 0; i < 2; i++) ('a reaction', () { final c = of(chats); say('reaction', {'chat': c, 'target_ts': int.parse(held(c)), 'from': one(3) ? '' : person(), 'emoji': of(const ['👍', '❤️']), if (one(3)) 'remove': true}); }),
    for (var i = 0; i < 2; i++) ('a receipt', () => say('receipt', {'from': person(), 'kind': of(const ['read', 'delivered']), 'ts': [for (final c in chats) if (one(2)) int.parse(held(c))]})),
    for (var i = 0; i < 2; i++) ('deleted there', () { final c = of(chats); say('deleted', {'chat': c, 'target_ts': int.parse(held(c))}); }),
    ('a name', () => say('name', named = listed())),
    ('the same name again', () => say('name', named)),
    ('a renamed person', () => say('name', {'aci': person(), 'name': 'Renamed ${++made}'})),
    ('a number', () => say('name', {'aci': person(), 'number': '+1555020${dice.nextInt(9)}'})),
    ('a new author', () => say('message', {...said(), 'chat': chats.last, 'group': true, 'from': 'new-${++made}', 'name': 'Author $made', 'mine': false})),
    ('a quote of someone nobody has named, then their name', () {
      say('message', {...said(), 'quote': {'ts': 1, 'author': 'quoted-${++made}', 'text': 'Quoted'}});
      say('name', {'aci': 'quoted-$made', 'name': 'Quoted $made'});
    }),
    ('contacts', () => say('contacts', {'list': [named = listed(), listed()]})),
    ('a group', () => say('group', {'id': chats.last, 'title': 'Crew ${dice.nextInt(3)}'})),
    ('sent', () => n.send(of(chats), 'Sent ${++made}')),
    ('a reply', () { final c = of(chats); return n.reply(c, held(c), 'Reply ${++made}'); }),
    ('files sent', () => n.sendFiles(of(chats), sent, caption: one(2) ? 'Two' : '')),
    ('reacted', () { final c = of(chats); return n.react(c, held(c), '👍', remove: one(2)); }),
    ('read', () => n.markRead(of(chats))),
    ('deleted here', () { final c = of(chats); return n.deleteMessage(c, held(c), forEveryone: one(2)); }),
    ('a profile', () => n.profileOf(user: person())),
    ('the group opened', () => n.groupDetails(chats.last)),
    ('a file asked for', () => _asked(n, dir, dice, chats)),
    ('the chat deleted here', () => n.deleteChat(of(chats))),
  ];
}

/// What can happen to WhatsApp's [chats], the last a group.
List<_Way> _whatsappWays(_WhatsApp n, wa.FakeHelper helper, Directory dir, Random dice, List<String> chats) {
  var made = 0;
  final asked = Random(dice.nextInt(1000000));
  var d = dice;
  bool one(int of) => d.nextInt(of) == 0;
  T of<T>(List<T> all) => all[d.nextInt(all.length)];
  String person() => of([chats.first, '15550122@s.whatsapp.net', '15550133@s.whatsapp.net']);
  String name() => of(const ['', 'Ana', 'Ben', 'Cleo Ng']);
  String held(String c) => n.messagesOf(c).isEmpty ? 'none' : of(n.messagesOf(c)).id;
  Map<String, Object?> said([String? chat]) {
    final c = chat ?? of<String>(chats), mine = one(3), group = c == chats.last, k = ++made;
    return {
      'chat': c, 'group': group, 'id': 'M$k', 'from': mine ? wa.me : (group ? person() : c), 'name': name(), 'mine': mine, 'ts': _t0 + 200000000 + k * 1000 - (one(4) ? 3500 : 0),
      'text': one(6) ? '' : 'Words $k',
      'media': [if (one(4)) {'pointer': {'kind': 'image', 'key': 'k$k'}, 'mime': 'image/png', 'name': 'f$k.png'}],
      if (one(3)) 'quote': {'id': held(c), 'author': person(), 'text': 'Quoted $k'},
      if (one(5)) 'reactions': {person(): '👍'},
    };
  }

  void say(String ev, Map<String, Object?> e) => helper.event({'ev': ev, ...e});
  Map<String, Object?> listed() => {'jid': person(), 'name': name(), if (one(2)) 'number': '+1555010${d.nextInt(9)}', if (one(2)) 'avatar': '/tmp/${d.nextInt(3)}.png'};
  var named = listed();
  Object? answer(Map<String, Object?> r) {
    switch (r['op']) {
      case 'send' || 'send_media':
        if (one(4)) throw StateError('Refused');
        return {'id': 'M${++made}', 'ts': _t0 + 200000000 + made * 1000};
      case 'contacts':
        return [listed()];
      case 'groups':
        return [{'id': chats.last, 'title': 'Crew ${d.nextInt(3)}'}];
      case 'group_info':
        return {'id': r['to'], 'title': 'Crew ${d.nextInt(3)}', 'avatar': '/tmp/${d.nextInt(3)}.png'};
    }
    return null;
  }

  // Files are read and written between: what is asked when may differ from one run to the next, the steps may not.
  helper.answer = (r) {
    d = asked;
    try {
      return answer(r);
    } finally {
      d = dice;
    }
  };
  final sent = [for (final x in ['a.png', 'b.png']) (File('${dir.path}/$x')..writeAsBytesSync([1])).path];
  return [
    for (var i = 0; i < 4; i++) ('a message', () => say('message', said())),
    ('one said again, with a name', () { final c = of(chats); say('message', {...said(c), 'id': held(c)}); }),
    ('history', () { final c = of(chats); say('history', {'chat': c, 'group': c == chats.last, 'name': name(), 'unread': 2, 'last': _t0 + 200000000 + made * 1000, 'messages': [for (var i = 0; i < 3; i++) said(c)]}); }),
    ('edited there', () { final c = of(chats); say('edited', {'chat': c, 'target_id': held(c), 'text': 'Edited ${++made}'}); }),
    for (var i = 0; i < 2; i++) ('a reaction', () { final c = of(chats); say('reaction', {'chat': c, 'target_id': held(c), 'from': one(3) ? wa.me : person(), 'emoji': of(const ['👍', '❤️']), if (one(3)) 'remove': true}); }),
    ('a receipt', () { final c = of(chats); say('receipt', {'chat': c, 'from': person(), 'kind': of(const ['read', 'delivered']), 'ids': [held(c), held(c)]}); }),
    for (var i = 0; i < 2; i++) ('deleted there', () { final c = of(chats); say('deleted', {'chat': c, 'target_id': held(c)}); }),
    ('a name', () => say('name', named = listed())),
    ('the same name again', () => say('name', named)),
    ('a renamed person', () => say('name', {'jid': person(), 'name': 'Renamed ${++made}'})),
    ('a number', () => say('name', {'jid': person(), 'number': '+1555020${dice.nextInt(9)}'})),
    ('a new author', () => say('message', {...said(), 'chat': chats.last, 'group': true, 'from': 'new-${++made}', 'name': 'Author $made', 'mine': false})),
    ('a quote of someone nobody has named, then their name', () {
      say('message', {...said(), 'quote': {'id': 'none', 'author': 'quoted-${++made}', 'text': 'Quoted'}});
      say('name', {'jid': 'quoted-$made', 'name': 'Quoted $made'});
    }),
    ('contacts', () => say('contacts', {'list': [named = listed(), listed()]})),
    ('a group', () => say('group', {'id': chats.last, 'title': 'Crew ${dice.nextInt(3)}'})),
    ('sent', () => n.send(of(chats), 'Sent ${++made}')),
    ('a reply', () { final c = of(chats); return n.reply(c, held(c), 'Reply ${++made}'); }),
    ('files sent', () => n.sendFiles(of(chats), sent, caption: one(2) ? 'Two' : '')),
    ('reacted', () { final c = of(chats); return n.react(c, held(c), '👍', remove: one(2)); }),
    ('read', () => n.markRead(of(chats))),
    ('deleted here', () { final c = of(chats); return n.deleteMessage(c, held(c), forEveryone: one(2)); }),
    ('the group opened', () => n.groupDetails(chats.last)),
    ('a file asked for', () => _asked(n, dir, dice, chats)),
    ('the chat deleted here', () => n.deleteChat(of(chats))),
  ];
}

/// What can happen to Matrix's [chats], the last a group.
List<_Way> _matrixWays(_Matrix n, mx.FakeHelper helper, Directory dir, Random dice, List<String> chats) {
  var made = 0;
  final asked = Random(dice.nextInt(1000000));
  var d = dice;
  bool one(int of) => d.nextInt(of) == 0;
  T of<T>(List<T> all) => all[d.nextInt(all.length)];
  String person() => of(const ['@jo:matrix.org', '@sam:matrix.org', '@kim:s']);
  String name() => of(const ['', 'Ana', 'Ben', 'Cleo Ng']);
  String held(String c) => n.messagesOf(c).isEmpty ? 'none' : of(n.messagesOf(c)).id;
  Map<String, Object?> room(String c) => {
    ...(c == chats.last ? mx.group() : mx.dm(unread: d.nextInt(3), invite: one(8))), 'id': c, 'title': one(4) ? '' : 'Room ${d.nextInt(4)}', 'ts': _t0 + 200000000 + made * 1000,
  };
  Map<String, Object?> said([String? chat]) {
    final c = chat ?? of<String>(chats), k = ++made;
    return {
      ...mx.msg(c, '\$m$k', from: one(3) ? mx.me : person(), name: name(), text: 'Words $k', ts: _t0 + 200000000 + k * 1000 - (one(4) ? 3500 : 0), undecryptable: one(8),
          replyTo: one(3) ? held(c) : null, thread: one(4) ? held(c) : null, media: [if (one(4)) {'mxc': 'mxc://s/$k', 'mime': 'image/png', 'name': 'f$k.png'}]),
    };
  }

  void say(String ev, Map<String, Object?> e) => helper.event({...e, 'ev': ev});
  Object? answer(Map<String, Object?> r) {
    switch (r['op']) {
      case 'rooms':
        return [for (final c in chats) if (!one(5)) room(c)];
      case 'send' || 'send_media' || 'react':
        if (one(4)) throw StateError('Refused');
        final id = '\$m${++made}';
        if (r['op'] == 'send' && one(2)) say('message', mx.msg('${r['room']}', id, from: mx.me, name: 'Matt', text: '${r['text']}', ts: _t0 + 200000000 + made * 1000));
        return {'id': id, if (r['op'] == 'send_media') 'media': {'mxc': 'mxc://s/$made', 'mime': r['mime'], 'name': r['name']}};
      case 'messages':
        final c = '${r['room']}';
        return {'messages': [for (var i = 0; i < 2; i++) said(c)], 'reactions': [{'room': c, 'id': '\$r${++made}', 'target': held(c), 'from': person(), 'emoji': '👍'}], 'end': 'e$made'};
      case 'redact':
        if (one(4)) throw StateError('Refused');
    }
    return null;
  }

  // Files are read and written between: what is asked when may differ from one run to the next, the steps may not.
  helper.answer = (r) {
    d = asked;
    try {
      return answer(r);
    } finally {
      d = dice;
    }
  };
  final sent = [for (final x in ['a.png', 'b.png']) (File('${dir.path}/$x')..writeAsBytesSync([1])).path];
  return [
    for (var i = 0; i < 4; i++) ('a message', () => say('message', said())),
    ('one said again', () { final c = of(chats); say('message', {...said(c), 'id': held(c)}); }),
    ('edited there', () { final c = of(chats), l = n.messagesOf(c); final m = l.isEmpty ? null : of(l); say('message', {...said(c), 'replaces': m?.id ?? 'none', 'from': m?.senderId}); }),
    for (var i = 0; i < 2; i++) ('a reaction', () { final c = of(chats); say('reaction', {'room': c, 'id': '\$r${++made}', 'target': held(c), 'from': one(3) ? mx.me : person(), 'emoji': of(const ['👍', '❤️'])}); }),
    ('a receipt', () { final c = of(chats); say('receipt', {'room': c, 'id': held(c), 'from': person()}); }),
    for (var i = 0; i < 2; i++) ('deleted there', () { final c = of(chats); say('redacted', {'room': c, 'target': held(c)}); }),
    for (var i = 0; i < 2; i++) ('a room', () => say('room', room(of(chats)))),
    ('a room gone', () => say('room_gone', {'room': of(chats)})),
    ('the rooms asked for again', () => say('synced', const {})),
    ('sent', () => n.send(of(chats), 'Sent ${++made}')),
    ('a reply', () { final c = of(chats); return n.reply(c, held(c), 'Reply ${++made}'); }),
    ('files sent', () => n.sendFiles(of(chats), sent, caption: one(2) ? 'Two' : '')),
    ('reacted', () { final c = of(chats); return n.react(c, held(c), '👍', remove: one(2)); }),
    ('read', () => n.markRead(of(chats))),
    ('deleted here', () { final c = of(chats); return n.deleteMessage(c, held(c), forEveryone: one(2)); }),
    ('more brought', () => n.load(of(chats), older: one(2))),
    ('a file asked for', () => _asked(n, dir, dice, chats)),
    ('the chat deleted here', () => n.deleteChat(of(chats))),
  ];
}

/// Asks for one of the files shown in [chats] that is not on this device, or has just come to be there.
Future<void> _asked(InboxNetwork n, Directory dir, Random dice, List<String> chats) async {
  final files = [for (final c in chats) for (final m in n.messagesOf(c)) for (final a in m.media) if (a.path == null) a.fileId];
  if (files.isEmpty) return;
  final f = files[dice.nextInt(files.length)];
  if (dice.nextBool()) File('${dir.path}/files/$f.png')..parent.createSync(recursive: true)..writeAsBytesSync([1, 2, 3]);
  await n.fileOf(f);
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
      perf('prof1', 'messages made for 10 reads of a chat of 200, nothing changed between', AccountHelper.debugMade, 'messages', most: 200); // 2,000 before
      perf('prof1', 'kept messages looked at to find what the 40 quoting ones quote, for those 10 reads', AccountHelper.debugLooked, 'messages', most: 200); // 79,600 before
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
      // The first of those messages is from someone with no name here until then: it may show in any chat, so that once
      // all of them are made again.
      perf('prof1', 'messages made for 10 rounds over 50 chats of 100, one message coming between rounds', AccountHelper.debugMade, 'messages', most: 11000); // 50,045 before
      perf('prof1', 'of those 500 reads, the ones a reader that goes by stampFor makes its own work again for', again, 'reads', most: 110); // 500 before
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
        perf('prof1', '${n.name}: messages made for 10 reads of a chat of 200, nothing changed between', made.count, 'messages', most: 200); // 2,000 before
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
        perf('prof1', '${n.name}: messages made for 10 rounds over 20 chats of 50, a receipt for one chat between rounds', made.count, 'messages', most: 1500); // 10,000 before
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
      final (n, helper) = await _account(dir, discordService, answer: (r) => switch (r['op']) {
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
      // A new picture, come with one of two chats with them, shows on both.
      helper.event({'ev': 'chat', 'id': '56', 'group': false, 'members': [{'id': 'U8'}], 'last': _t0});
      await settle();
      expect([for (final c in n.chats) (c.title, c.avatar)], [('Ana', '/tmp/ana.png'), ('Ana', '/tmp/ana.png')]);
      helper.event({'ev': 'chat', 'id': '55', 'group': false, 'members': [{'id': 'U8', 'name': 'Ana'}], 'avatar': '/tmp/new.png'});
      await settle();
      expect((n.chatById('55')!.avatar, n.chatById('56')!.avatar), ('/tmp/new.png', '/tmp/new.png'));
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

    // A picture asks for its file as it is drawn, and is drawn again only for a message made anew (lib/ui/inbox/inbox_ui.dart).
    test('files: one that could not be had is asked for again when its chat is next drawn', () async {
      Object? refused(Map<String, Object?> r) => r['op'] == 'download' ? throw StateError('refused') : null;
      final slack = FakeHelper()..linked = true..answer = refused, signal = sig.FakeHelper()..linked = true..answer = refused, whatsapp = wa.FakeHelper()..linked = true..answer = refused;
      final matrix = mx.FakeHelper()..status = mx.signedIn..answer = (r) => r['op'] == 'rooms' ? [mx.dm()] : refused(r);
      Map<String, Object?> picture(String chat, Map<String, Object?> pointer) =>
          {'ev': 'message', 'chat': chat, 'group': false, 'id': 'p1', 'from': chat, 'mine': false, 'ts': _t0, 'text': '', 'media': [{'pointer': pointer, 'mime': 'image/png', 'name': 'p.png'}]};
      for (final (n, chat, comes) in <(InboxNetwork, String, void Function())>[
        (AccountHelper(messengerService, link: () async => slack, folder: '${dir.path}/messenger'), 'jo', () => slack.event(picture('jo', {'url': 'u1'}))),
        (Signal(link: () async => signal, folder: '${dir.path}/signal'), 'aci-jo', () => signal.event(picture('aci-jo', {'key': 'k1'}))),
        (WhatsApp(link: () async => whatsapp, folder: '${dir.path}/whatsapp'), wa.jo, () => whatsapp.event(picture(wa.jo, {'kind': 'image'}))),
        (Matrix(link: () async => matrix, folder: '${dir.path}/matrix'), '!dm:matrix.org', () => matrix.event(mx.msg('!dm:matrix.org', r'$p', text: '', ts: _t0, media: [{'mxc': 'mxc://s/a', 'mime': 'image/png', 'name': 'p.png'}]))),
      ]) {
        addTearDown(n.dispose);
        await n.start(AppState());
        await settle();
        comes();
        await settle();
        final was = n.messagesOf(chat).single;
        expect(n.messagesOf(chat).single, same(was), reason: '${n.id}: nothing has changed');
        expect(await n.fileOf(was.media.single.fileId), isNull);
        expect(n.messagesOf(chat).single, isNot(same(was)), reason: n.id);
      }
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

    test('one said back while it goes, given up on before its answer comes: shown from then on, though nobody is told', () async {
      final other = {..._acme, 'id': 'T2', 'name': 'Other'};
      final (n, helper) = await _slack(dir, chats: 2, held: 1);
      addTearDown(n.dispose);
      helper.answer = (r) {
        if (r['op'] == 'workspaces') return [_acme, other];
        if (r['op'] != 'send') return null;
        // The other workspace signs out meanwhile: what was asked before is not taken any more.
        helper.event(_said('T1-D1', '1763500000.000001', 'Echoed', from: 'U1', name: 'Matt', mine: true, ts: _t0 + 300000000));
        helper.event({'ev': 'unlinked', 'team': 'T2'});
        return {'id': '1763500000.000001', 'ts': _t0 + 300000000};
      };
      helper.event({'ev': 'workspaces'});
      await settle();
      List<String> states() => [for (final m in n.messagesOf('T1-D1')) if (m.text == 'Echoed') m.state];
      final told = <List<String>>[];
      n.addListener(() => told.add(states()));
      await n.send('T1-D1', 'Echoed');
      expect(told.last, ['sending'], reason: 'the one said back is left out while its answer is waited for');
      expect(states(), unorderedEquals(['sending', 'sent']));
    });

    test('a chat said again whose followed message goes with it: told in the middle of it, and right at its end', () async {
      final (n, helper) = await _slack(dir, chats: 1, held: 0);
      addTearDown(n.dispose);
      const chat = {'ev': 'chat', 'id': 'T1-C9', 'team': 'T1', 'kind': 'channel', 'group': true, 'can_send': true};
      helper.event({'ev': 'name', 'id': 'U6', 'name': 'Ben'});
      helper.event({...chat, 'member': true, 'members': [{'id': 'U5', 'name': 'Ana'}]});
      helper.event(_said('T1-C9', '1763300000.000001', 'Hi', name: 'Ana', from: 'U5'));
      await settle();
      final ref = WorkspaceRef.capture(n, 'T1-C9', message: n.messagesOf('T1-C9').single)!;
      n.sources.save(WorkspaceVault.personal, ref, 'Followed', watch: true);
      final told = <String>[];
      n.addListener(() => told.add(n.chatById('T1-C9')!.title));
      helper.event({...chat, 'member': false, 'members': [{'id': 'U6', 'name': 'Ben'}]});
      await settle();
      expect(told, ['Ana', 'Ben']);
      expect(n.chats.singleWhere((c) => c.id == 'T1-C9').title, 'Ben');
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
      // A chat found to be a group by a message that is here already, which tells nobody.
      helper.event(said('g2', _t0 + 7, 'Hi'));
      await settle();
      expect((n.chatById('g2')!.group, n.chatById('g2')!.title), (false, 'Signal contact'));
      helper.event(said('g2', _t0 + 7, 'Hi', group: true));
      await settle();
      expect((n.chatById('g2')!.group, n.chatById('g2')!.title), (true, 'Signal group'));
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
      // A chat found to be a group by a message that is here already, which tells nobody.
      helper.event(said(wa.sam, 'S1', 'Hi', from: wa.sam));
      await wa.drain();
      expect(n.chatById(wa.sam)!.group, isFalse);
      helper.event({...said(wa.sam, 'S1', 'Hi', from: wa.sam), 'group': true});
      await wa.drain();
      expect(n.chatById(wa.sam)!.group, isTrue);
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

  test('prof1, prof3: what is kept goes only when it may read otherwise: not for someone typing, nor for another chat', () async {
    final (n, helper) = await _slack(dir, chats: 5, held: 20);
    addTearDown(n.dispose);
    helper.event(_news(1, 1));
    await settle();
    final (list, row, stamp) = (n.messagesOf('T1-D1'), n.chatById('T1-D1'), n.stampFor('T1-D1'));
    expect(n.chats, hasLength(5));
    var told = 0;
    n.addListener(() => told++);
    AccountHelper.debugMade = AccountHelper.debugChatRows = 0;
    helper.event({'ev': 'typing', 'chat': 'T1-D1', 'from': 'U9'});
    helper.event({'ev': 'chat', 'id': 'T1-D2', 'team': 'T1', 'kind': 'dm', 'unread': 2, 'last': _t0 + 300000000, 'members': [{'id': 'U9', 'name': 'Nia'}]});
    helper.event(_news(3, 2));
    await settle();
    expect(told, 3, reason: 'everyone is told as ever');
    expect(n.typingIn('T1-D1'), ['Nia']);
    expect(n.messagesOf('T1-D1'), same(list));
    expect(n.chatById('T1-D1'), same(row));
    expect(n.stampFor('T1-D1'), stamp);
    expect([for (final c in n.chats) (c.id, c.unread)].take(3), [('T1-D2', 2), ('T1-D3', 1), ('T1-D1', 1)]);
    expect((AccountHelper.debugMade, AccountHelper.debugChatRows), (0, 2), reason: 'the two that changed');
    // A name that is new may show anywhere.
    helper.event({'ev': 'chat', 'id': 'T1-D2', 'team': 'T1', 'kind': 'dm', 'members': [{'id': 'U9', 'name': 'Nia Oda'}]});
    await settle();
    expect(n.messagesOf('T1-D1').last.sender, 'Nia Oda');
    expect(n.stampFor('T1-D1'), isNot(stamp));
  });

  test('prof1, prof3: what changes while everyone is told of someone typing is shown at once', () async {
    final (n, helper) = await _slack(dir, chats: 2, held: 1);
    addTearDown(n.dispose);
    helper.event(_news(1, 1));
    await settle();
    // An open chat marks itself read whatever it is told of (lib/ui/inbox/inbox_ui.dart).
    n.addListener(() {
      if (n.chatById('T1-D1')!.unread > 0) unawaited(n.markRead('T1-D1'));
    });
    expect((n.chatById('T1-D1')!.unread, n.shownChats.first.unread), (1, 1));
    helper.event({'ev': 'typing', 'chat': 'T1-D1', 'from': 'U9'});
    await settle();
    expect(n.typingIn('T1-D1'), ['Nia']);
    expect((n.chatById('T1-D1')!.unread, n.shownChats.first.unread), (0, 0));
  });

  test('prof1: Matrix and Signal tell an open chat of its own room, not of another\'s, and of a receipt only where it shows', () async {
    final x = mx.FakeHelper()
      ..status = mx.signedIn
      ..answer = (r) => r['op'] == 'rooms' ? [mx.dm(), mx.group()] : null;
    final matrix = Matrix(link: () async => x, folder: '${dir.path}/matrix');
    final s = sig.FakeHelper()..linked = true;
    final signal = Signal(link: () async => s, folder: '${dir.path}/signal');
    addTearDown(matrix.dispose);
    addTearDown(signal.dispose);
    await matrix.start(AppState());
    await signal.start(AppState());
    await settle();
    const dm = '!dm:matrix.org', crew = '!crew:matrix.org';
    x.event(mx.msg(dm, r'$1', from: mx.me, ts: _t0));
    x.event(mx.msg(crew, r'$2', from: mx.me, ts: _t0));
    for (final (i, chat) in ['aci-jo', 'aci-sam'].indexed) {
      s.event({'ev': 'message', 'chat': chat, 'group': false, 'from': '', 'mine': true, 'ts': _t0 + i, 'text': 'Hi', 'media': const <Object?>[]});
    }
    await settle();
    // How often the first, the second, and whoever watches the whole network were told.
    List<int> watch(InboxNetwork n, String a, String b) {
      final told = [0, 0, 0];
      n.changesFor(a).addListener(() => told[0]++);
      n.changesFor(b).addListener(() => told[1]++);
      n.addListener(() => told[2]++);
      return told;
    }

    final rooms = watch(matrix, dm, crew);
    x.event({...mx.group(), 'ev': 'room', 'title': 'Climbers'});
    await settle();
    expect(rooms, [0, 1, 1]);
    expect(matrix.chatById(crew)!.title, 'Climbers');
    // A message brought, or read: every screen shows both as sent, so nobody is told and what is kept stays.
    final had = matrix.messagesOf(dm);
    x.event({'ev': 'receipt', 'room': dm, 'id': r'$1', 'from': '@jo:matrix.org'});
    await settle();
    expect(rooms, [0, 1, 1]);
    expect(matrix.messagesOf(dm), same(had));

    final people = watch(signal, 'aci-jo', 'aci-sam');
    s.event({'ev': 'receipt', 'from': 'aci-jo', 'kind': 'read', 'ts': [_t0]});
    s.event({'ev': 'receipt', 'from': 'aci-jo', 'kind': 'delivered', 'ts': [_t0, _t0 + 1]});
    await settle();
    expect(people, [0, 0, 0], reason: 'read already there, delivered here');
    s.event({'ev': 'message', 'chat': 'aci-jo', 'group': false, 'from': '', 'mine': true, 'ts': _t0 + 9, 'text': 'Hi', 'media': const <Object?>[]});
    await settle();
    expect(people, [1, 0, 1]);
    final list = signal.messagesOf('aci-jo');
    s.event({'ev': 'receipt', 'from': 'aci-jo', 'kind': 'read', 'ts': [_t0 + 1, _t0 + 9]});
    s.event({'ev': 'receipt', 'from': 'aci-kim', 'kind': 'read', 'ts': [_t0 + 1, _t0 + 9]});
    await settle();
    expect(people, [1, 0, 1], reason: 'one in each, and the next reader in a group');
    expect(signal.messagesOf('aci-jo'), same(list));
    // One still going, as far as this device knew, reads as sent from then on: its chat is told.
    s.answer = (_) => throw StateError('No answer');
    await signal.send('aci-sam', 'On my way');
    expect((people[1], signal.messagesOf('aci-sam').last.state), (2, 'failed'));
    s.event({'ev': 'receipt', 'from': 'aci-sam', 'kind': 'delivered', 'ts': [int.parse(signal.messagesOf('aci-sam').last.id)]});
    await settle();
    expect((people[0], people[1], signal.messagesOf('aci-sam').last.state), (2, 3, 'sent'));
  });

  test('prof1: no more than 8,000 finished messages are held, and those held are found again each time round', () async {
    final (n, _) = await _slack(dir, held: 100);
    addTearDown(n.dispose);
    int round() {
      AccountHelper.debugMade = 0;
      for (var c = 0; c < 200; c++) {
        expect(n.shownMessages('T1-D$c'), hasLength(100));
      }
      return AccountHelper.debugMade;
    }

    expect(round(), 20000);
    perf('prof1', 'finished messages held after 200 chats of 100 are read', n.debugKeptMessages, 'messages');
    expect(n.debugKeptMessages, 8000);
    expect(round(), 12000, reason: 'the 80 chats that fit are not made again, whatever is read between');
    // The chat that is open is read over and over: it is held, whatever has to go for it.
    n.shownMessages('T1-D150');
    n.shownMessages('T1-D150');
    AccountHelper.debugMade = 0;
    n.shownMessages('T1-D150');
    n.shownMessages('T1-D79');
    n.shownMessages('T1-D150');
    expect(AccountHelper.debugMade, 0);
    expect(n.debugKeptMessages, 8000);
  });

  // Not one kind of change after another but many at random, one on top of the other: whatever was kept is read again at
  // each of them, as the listeners are told and at every turn after, and held against what is made anew just then.
  group('prof1, prof3: what is kept and what is made anew are alike, whatever comes', () {
    final seeds = [for (var i = 0; i < 2; i++) i + 1];

    for (final (service, chats, team, me) in [
      (slackService, ['T1-D0', 'T1-D1', 'T1-D2', 'T1-C3'], 'T1', 'U1'),
      (discordService, ['55', '56', 'guild:1:21', 'guild:1:22'], '1', 'U1'),
      (messengerService, ['jo', 'sam', 'crew'], null, 'me-1'),
    ]) {
      test(service.name, () async {
        for (final seed in seeds) {
          final here = Directory('${dir.path}/$seed')..createSync();
          final dice = Random(seed);
          final (n, helper) = await _account(here, service);
          final ways = _accountWays(n, helper, here, dice, chats, team: team, me: me);
          helper.event({'ev': 'workspaces'});
          for (final c in chats) {
            helper.event({'ev': 'chat', 'id': c, 'team': ?team, 'group': c == chats.last, 'kind': c.startsWith('guild:') || c == 'T1-C3' ? 'channel' : 'dm', 'member': true, 'can_send': true, 'last': _t0});
          }
          await settle();
          final moved = await _alike(n, n.drop, dice, chats, ways);
          expect(moved.values.fold(0, (a, b) => a + b), greaterThan(60), reason: '$moved');
          n.dispose();
        }
      });
    }

    test('Signal and WhatsApp opened again over what was kept: the names come before the groups, and tell nobody', () async {
      final s = sig.FakeHelper()..linked = true, w = wa.FakeHelper()..linked = true;
      Signal signal() => Signal(link: () async => s, folder: '${dir.path}/signal');
      WhatsApp whatsapp() => WhatsApp(link: () async => w, folder: '${dir.path}/whatsapp');
      final (before, beside) = (signal(), whatsapp());
      await before.start(AppState());
      await beside.start(AppState());
      await settle();
      s.event({'ev': 'message', 'chat': 'g1', 'group': true, 'from': 'aci-jo', 'mine': false, 'ts': _t0, 'text': 'Hi', 'media': const <Object?>[]});
      w.event({'ev': 'message', 'chat': wa.crew, 'group': true, 'id': 'G1', 'from': wa.jo, 'mine': false, 'ts': _t0, 'text': 'Hi', 'media': const <Object?>[]});
      await settle();
      before.flush();
      beside.flush();
      // Written there and then, unless the write had begun by itself, on a machine that took its time.
      while (dir.listSync(recursive: true).where((f) => f.path.endsWith('chats.json')).length < 2) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      before.dispose();
      beside.dispose();
      s.answer = (r) => switch (r['op']) { 'contacts' => [{'aci': 'aci-jo', 'name': 'Jo'}], 'groups' => [{'id': 'g1', 'title': 'Crew'}], _ => null };
      w.answer = (r) => switch (r['op']) { 'contacts' => [{'jid': wa.jo, 'name': 'Jo'}], 'groups' => [{'id': wa.crew, 'title': 'Crew'}], _ => null };
      for (final (n, chat) in <(InboxNetwork, String)>[(signal(), 'g1'), (whatsapp(), wa.crew)]) {
        final read = <String>[];
        void look() {
          final line = '${n.chatById(chat)?.title}: ${n.messagesOf(chat).firstOrNull?.sender}';
          if (read.lastOrNull != line) read.add(line);
        }

        await n.start(AppState());
        for (var turn = 0; turn < 60; turn++) {
          look();
          await Future<void>.value();
        }
        expect(read, ['${n.name} group: ${n is WhatsApp ? '+15550100' : ''}', '${n.name} group: Jo', 'Crew: Jo'], reason: 'each as it comes');
        n.dispose();
      }
    });

    test('Signal', () async {
      for (final seed in seeds) {
        final here = Directory('${dir.path}/$seed')..createSync();
        final dice = Random(seed);
        final helper = sig.FakeHelper()..linked = true;
        final n = _Signal(link: () async => helper, folder: here.path);
        const chats = ['aci-jo', 'aci-sam', 'g1'];
        final ways = _signalWays(n, helper, here, dice, chats);
        await n.start(AppState());
        await settle();
        final moved = await _alike(n, n.drop, dice, chats, ways);
        expect(moved.values.fold(0, (a, b) => a + b), greaterThan(60), reason: '$moved');
        n.dispose();
      }
    });

    test('WhatsApp', () async {
      for (final seed in seeds) {
        final here = Directory('${dir.path}/$seed')..createSync();
        final dice = Random(seed);
        final helper = wa.FakeHelper()..linked = true;
        final n = _WhatsApp(link: () async => helper, folder: here.path);
        const chats = [wa.jo, wa.sam, wa.crew];
        final ways = _whatsappWays(n, helper, here, dice, chats);
        await n.start(AppState());
        await settle();
        final moved = await _alike(n, n.drop, dice, chats, ways);
        expect(moved.values.fold(0, (a, b) => a + b), greaterThan(60), reason: '$moved');
        n.dispose();
      }
    });

    test('Matrix', () async {
      for (final seed in seeds) {
        final here = Directory('${dir.path}/$seed')..createSync();
        final dice = Random(seed);
        final helper = mx.FakeHelper()..status = mx.signedIn;
        final n = _Matrix(link: () async => helper, folder: here.path);
        const chats = ['!dm:matrix.org', '!two:matrix.org', '!crew:matrix.org'];
        final ways = _matrixWays(n, helper, here, dice, chats);
        await n.start(AppState());
        await settle();
        final moved = await _alike(n, n.drop, dice, chats, ways);
        expect(moved.values.fold(0, (a, b) => a + b), greaterThan(60), reason: '$moved');
        n.dispose();
      }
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
      perf('prof2', 'chats the Human check goes over for 100 messages into a network of 200 chats, nobody new', HumanCheck.debugVisited, 'chats', most: 20000); // 40,000 before
      perf('prof3', 'chat rows made for those 100 messages, the Human check and the alerts watching', AccountHelper.debugChatRows, 'rows', most: 300); // 60,000 before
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
      perf('prof3', 'chat rows made while 200 chats are said again one after another (connecting), the Human check and the alerts watching', AccountHelper.debugChatRows, 'rows', most: 200); // 120,000 before
      perf('prof1', 'messages made for the open chat of 100 meanwhile, drawn again at each of those 200 events', AccountHelper.debugMade, 'messages', most: 200); // 20,000 before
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
      perf('prof3', 'chat rows made for 10 readings of a list of 200 chats and of one chat\'s row, nothing changed between', AccountHelper.debugChatRows, 'rows', most: 200); // 2,010 before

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
        perf('prof3', '${net.name}: chat rows made for 10 readings of a list of 50 chats, nothing changed between', made.count, 'rows', most: 50); // 500 before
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

  // Whom the Human check holds, and when, is held to by its own tests (test/inbox/human_check_test.dart); here, that a look is
  // left out only where nothing it goes by is other than at the last one.
  group('prof2: only a second look at the very same is left out', () {
    final began = DateTime(2026, 12, 21, 12);
    late GateNet net;
    late HumanCheck check;
    late DateTime now;
    late HumanCheckChoices choices;
    InboxChat chat(String id, {int minutes = 5, bool group = false}) =>
        InboxChat(network: 'signal', id: id, title: 'Someone $id', date: began.add(Duration(minutes: minutes)), snippet: 'Hi there', unread: 1, group: group);

    setUp(() {
      now = began;
      choices = const HumanCheckChoices(networks: {'signal'});
      net = GateNet('signal')..chatList = [chat('old', minutes: -60)];
      net.listStore = AppState();
      final kept = <String, String>{};
      check = HumanCheck(choices: () => choices, read: (k) => kept[k] ?? '', write: (k, v) => kept[k] = v, now: () => now);
      HumanCheck.instance = check;
      check.watch(Inbox.of([net]));
    });

    /// How many chats a look goes over.
    int looked(void Function() go) {
      HumanCheck.debugVisited = 0;
      go();
      return HumanCheck.debugVisited;
    }

    test('one for each change, however many ask', () {
      expect(looked(() => net.set([chat('old', minutes: -60), chat('older', minutes: -90)])), 2);
      expect(looked(() => check.review(net)), 2, reason: 'the last one took down the second as there before');
      expect(looked(() => check.review(net)), 0);
      expect(looked(() => net.set(net.chatList)), 2);
      expect(looked(() => check.review(net)), 0);
    });

    test('a chat waiting to be looked at is asked for again when it is due, with nothing told of meanwhile', () async {
      var loads = 0;
      net.loading = () {
        loads++;
        throw StateError('away');
      };
      net.set([...net.chatList, chat('new')]);
      await pumpEventQueue();
      expect((loads, check.recordOf('signal', 'new')!.state, net.shownChats.length), (1, HoldState.checking, 1));
      now = began.add(const Duration(seconds: 59));
      expect(looked(() => check.review(net)), 2);
      expect(looked(() => check.review(net)), 0);
      expect(loads, 1);
      now = began.add(const Duration(seconds: 60));
      expect(looked(() => check.review(net)), 2);
      await pumpEventQueue();
      expect(loads, 2);
      now = began.add(const Duration(seconds: 119));
      check.review(net);
      expect(looked(() => check.review(net)), 0);
      now = began.add(const Duration(seconds: 120));
      net.loading = null;
      check.review(net);
      await pumpEventQueue();
      expect((net.sent.single.$1, check.recordOf('signal', 'new')!.state), ('new', HoldState.asked));
    });

    test('the choice of groups, and the lists of who is deleted and blocked here, are gone by though nothing is told', () async {
      net.setLocal('deleted', 'gone', true);
      net.setLocal('blocked', 'shut', true);
      net.set([...net.chatList, chat('crew', group: true), chat('gone'), chat('shut')]);

      /// All it holds asked by now, and nothing more to do: the next look is left out.
      Future<void> still() async {
        await pumpEventQueue();
        check.review(net);
        expect(looked(() => check.review(net)), 0);
      }

      await still();
      expect(check.held(net), isEmpty);
      choices = const HumanCheckChoices(networks: {'signal'}, groups: true);
      check.review(net);
      expect(check.held(net), {'crew'});
      await still();
      net.setLocal('deleted', 'gone', false);
      check.review(net);
      expect(check.held(net), {'crew', 'gone'});
      await still();
      net.setLocal('blocked', 'shut', false);
      check.review(net);
      expect(check.held(net), {'crew', 'gone', 'shut'});
      await still();
      expect(net.sent.map((s) => s.$1), ['crew', 'gone', 'shut']);
    });

    test('its own records: looked at again once one changes, by what comes of a look or by hand', () async {
      net.failSends = true;
      net.set([...net.chatList, chat('new')]);
      check.review(net);
      expect(looked(() => check.review(net)), 0, reason: 'being asked, and due in a minute');
      await pumpEventQueue();
      expect(check.recordOf('signal', 'new')!.state, HoldState.unsent, reason: 'refused, which the network tells nobody of');
      expect(looked(() => check.review(net)), 2);
      expect(looked(() => check.review(net)), 0);
      expect(looked(() => check.release(net, 'new')), 2);
      expect(net.shownChats, hasLength(2));
    });
  });
}
