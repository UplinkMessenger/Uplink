// A loaded machine takes its time over 40,000 messages; a test cut short would go on counting under the ones after it.
@Timeout(Duration(minutes: 10))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ai/qwen.dart';
import 'package:ghost_messaging/ai/summary_language.dart';
import 'package:ghost_messaging/ai/summary_sync.dart';
import 'package:ghost_messaging/app_core.dart' show AppCore;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/mentions.dart' show Mention;
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/workspaces.dart';
import 'package:ghost_messaging/l10n/words.dart';
import 'package:ghost_messaging/ai/local_ai.dart';
import 'package:uplink_routes/carrier.dart' show Peer;
import 'package:uplink_crypto/crypto.dart' show NetCrypto, NetKeys;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner, RoomEvent;
import 'package:ghost_messaging/net/net.dart';
import 'package:uplink_crypto/packet.dart' show Envelope;
import 'package:ghost_messaging/net/switchboard.dart' show Received;
import 'package:ghost_messaging/tldr/dashboard.dart';
import 'package:ghost_messaging/topics/topics.dart';
import 'package:ghost_messaging/ui/chat/chat_rail.dart';
import 'package:ghost_messaging/ui/calls/hangout_screen.dart' show HangoutChat;
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/tldr/tldr_dashboard.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/voice.dart' show SpaceKind, VoiceChannel, VoiceRoute;

import '../ai/summary_storage.dart';
import '../inbox/inbox_account_helper_test.dart' as helper show FakeHelper, settle;
import '../support/circle_records.dart';
import '../support/list_harness.dart';
import '../support/listed_friends.dart';
import '../support/space_store.dart';

/// The sixth performance audit, batch "tldr": the TL;DR's counting again (rail1), the chat map's sections (rail3) and
/// its kept summaries (rail4), and the look for messages of a followed topic (rail5). Each measurement prints
/// `PERF|<finding>|<what>|<number>|<unit>`.
void perf(String finding, String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

double _median(List<int> micros) {
  final sorted = [...micros]..sort();
  return sorted[sorted.length ~/ 2] / 1000;
}

/// How long [what] takes, the median of [times] in milliseconds: on a machine that does other things too.
Future<double> _timed(int times, FutureOr<void> Function(int i) what) async {
  final took = <int>[];
  for (var i = 0; i < times; i++) {
    final watch = Stopwatch()..start();
    await what(i);
    took.add(watch.elapsedMicroseconds);
  }
  return _median(took);
}

// --- spaces ----------------------------------------------------------------------------------------------------------

/// Friends that count how often one is looked for by id, each a walk of the list.
class _Friends extends Buddies {
  _Friends(int friends, {List<String> blocked = const []}) : super(ListedFriends()) {
    put(friends, blocked);
  }

  int byIds = 0;

  void put(int friends, List<String> blocked) {
    all = [
      for (var i = 0; i < friends; i++) Buddy(username: 'friend$i', id: 'f$i', key: '', name: 'Friend $i'),
      for (final id in blocked) Buddy(username: 'blocked-$id', id: id, key: '', state: 'blocked'),
    ];
    notifyListeners();
  }

  @override
  Buddy? byId(String id) {
    byIds++;
    return super.byId(id);
  }
}

class _NoRoute implements VoiceRoute {
  _NoRoute(this.me);
  @override
  final String me;
  @override
  Future<List<String>> join(String room, String token) async => const [];
  @override
  void leave(String room) {}
  @override
  void send(String room, Uint8List bytes) {}
  @override
  void look(String room, String token) {}
  @override
  void unlook(String room) {}
  @override
  Stream<RoomEvent> get events => const Stream.empty();
  @override
  Stream<({String room, String from, Uint8List bytes})> get packets => const Stream.empty();
  @override
  Stream<({String room, List<String> members})> get looks => const Stream.empty();
}

final _mine = NetKeys.generate();

/// [c]'s room as this device holds it, with [said] in it. Whatever it tells, spaces' listeners hear, as they do of a
/// room the app opens (Voice.hangoutFor).
HangoutRoom _room(VoiceChannel c, List<HangoutMessage> said) {
  final store = MemoryHangoutStore()
    ..keepRoster(c.chatRoom, Roster.first(c.owner, kind: SpaceKind.text))
    ..keepMessages(c.chatRoom, said);
  final room = HangoutRoom(channel: c, route: _NoRoute(_mine.id), name: 'Me', signer: KeysSigner(_mine), store: store);
  room.addListener(_heard);
  Voice.instance.putHangout(room);
  return room;
}

/// Spaces' listeners told, as a room's news tells them.
void _heard() => Voice.instance.view(null);

/// [room]'s own listeners told, and spaces' with them.
// ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
void _tells(HangoutRoom room) => room.notifyListeners();

/// What twelve people said in the space numbered [s], one thing every [every], the newest a moment ago; the oldest
/// first.
List<HangoutMessage> _said(int s, int messages, {Duration every = const Duration(seconds: 40), DateTime? now}) {
  final at = (now ?? DateTime.now()).millisecondsSinceEpoch;
  return [
    for (var i = 0; i < messages; i++)
      HangoutMessage(id: 's$s-$i', from: 'p${i % 12}', name: 'Person ${i % 12}', text: 'Message $i of space $s, in a few more words than one', at: at - (messages - i) * every.inMilliseconds),
  ];
}

/// [spaces] spaces of the person's own, each with [messages] in it from the last day.
List<HangoutRoom> _spaces(int spaces, int messages, {DateTime? now}) {
  final own = [for (var s = 0; s < spaces; s++) VoiceChannel.make('Space $s', owner: NetCrypto.hex(_mine.public), kind: SpaceKind.text)];
  Voice.instance.own = own;
  return [for (final (s, c) in own.indexed) _room(c, _said(s, messages, now: now))];
}

// --- other networks ----------------------------------------------------------------------------------------------------

/// A network with many chats, all held here, that counts how often a chat's messages are asked for. It says who wrote
/// one by the name it has for them now ([names]), as Signal does, and keeps a message as it made it while that stands.
class _Busy extends InboxNetwork {
  _Busy({int chats = 40, int each = 100, DateTime? now}) {
    listStore = AppState();
    final at = now ?? DateTime.now();
    for (var c = 0; c < chats; c++) {
      held['c$c'] = [
        for (var m = 0; m < each; m++)
          InboxMessage(id: '$c-$m', text: 'Message $m of chat $c, in a few more words than one', senderId: 'u${(m + c) % 7}', date: at.subtract(Duration(minutes: each - m, seconds: c)), mine: m % 5 == 4),
      ];
      rows['c$c'] = InboxChat(network: id, id: 'c$c', title: 'Chat $c', group: c.isEven, date: held['c$c']!.last.date, snippet: 'Message ${each - 1} of chat $c');
    }
  }

  final held = <String, List<InboxMessage>>{};
  final rows = <String, InboxChat>{};
  final names = {for (var u = 0; u < 7; u++) 'u$u': 'User $u'};

  final _made = <(InboxMessage, String), InboxMessage>{};

  /// How often a chat's messages were asked for.
  int reads = 0;

  void row(String chat, {String? title, DateTime? date, int? unread, bool? muted, String? avatar}) {
    final c = rows[chat]!;
    rows[chat] = InboxChat(
        network: id, id: chat, title: title ?? c.title, group: c.group, date: date ?? c.date, snippet: c.snippet, unread: unread ?? c.unread, muted: muted ?? c.muted, avatar: avatar ?? c.avatar);
  }

  /// [text] comes into [chat], and the network says so of that chat alone.
  void come(String chat, String text, {String from = 'u1', bool mentioned = false, DateTime? at}) {
    final when = at ?? DateTime.now();
    held[chat] = [...held[chat]!, InboxMessage(id: '$chat-new-${held[chat]!.length}', text: text, senderId: from, date: when, mine: false, mentioned: mentioned)];
    row(chat, date: when, unread: rows[chat]!.unread + 1);
    notifyChat(chat);
  }

  void said() => notifyListeners();

  /// Whether anything listens to it.
  bool get heard => hasListeners;

  @override
  String get id => 'busy';
  @override
  String get name => 'Busy';
  @override
  InboxState state = InboxState.ready;
  @override
  String? get error => null;
  @override
  String? get account => '@me';
  @override
  List<InboxChat> get chats => rows.values.toList()..sort((a, b) => b.date.compareTo(a.date));
  @override
  List<InboxMessage> messagesOf(String chatId) {
    reads++;
    return [
      for (final m in held[chatId] ?? const <InboxMessage>[])
        if (m.mine || !names.containsKey(m.senderId)) m
        else _made[(m, names[m.senderId]!)] ??= InboxMessage(id: m.id, text: m.text, senderId: m.senderId, sender: names[m.senderId]!, date: m.date, mine: false, mentioned: m.mentioned),
    ];
  }

  @override
  Future<void> load(String chatId, {bool older = false}) async {}
  @override
  Future<void> send(String chatId, String text) async {}
  @override
  Future<void> markRead(String chatId) async {
    row(chatId, unread: 0);
    notifyChat(chatId);
  }

  @override
  set watching(String? chatId) {}
  @override
  Future<void> start(AppState app) async {}
  @override
  Future<void> signOut() async {}
}

/// A Slack as the app has it, that counts how often a chat's messages are asked for and how many it makes for it.
class _Slack extends AccountHelper {
  _Slack(helper.FakeHelper link, String folder) : super(slackService, link: (() async => link.lines), folder: folder);
  int reads = 0, made = 0;

  @override
  List<InboxMessage> messagesOf(String chatId) {
    final out = super.messagesOf(chatId);
    reads++;
    made += out.length;
    return out;
  }
}

/// All that a day's cards say, as words to compare: what a card shows, opens and hands to the model.
String _cards(TldrDay day) => [
      for (final c in day.cards)
        [
          c.key, c.kind.name, c.title, c.where, c.count, c.unread, c.mentioned, c.mention, c.last, c.sourceId, c.networkId, c.replyKey, c.transcript(), c.writers.join('/'), //
          c.message?.id, c.circle?.name,
          switch (c.opens) {
            final InboxChat chat => [chat.id, chat.title, chat.date, chat.snippet, chat.unread, chat.group, chat.avatar, chat.lastFromMe, chat.pinned, chat.muted].join('~'),
            final VoiceChannel v => [v.seed, v.name, v.circle, v.kind.name, v.owner].join('~'),
            _ => '',
          },
          for (final p in c.people) [p.address, p.name, p.photo],
          for (final e in c.events) [e.id, e.line, e.space?.seed, e.space?.name, e.tagged, for (final a in e.assets) '${a.kind}:${a.label}:${a.path}:${a.thumb?.length}'],
        ].join('|'),
    ].join('\n');

/// A day that is let go of after its test where the test failed before it came to that: left going, it would count along
/// in the tests that follow.
class _Day extends TldrDay {
  _Day({required super.app, super.scope, super.clock}) {
    going.add(this);
  }
  static final going = <_Day>{};

  @override
  void dispose() {
    going.remove(this);
    super.dispose();
  }
}

/// What a day begun now would say: with nothing kept from before.
String _afresh(TldrDay day, DateTime Function() clock) {
  final fresh = _Day(app: day.app, scope: day.scope, clock: clock)..start();
  final out = _cards(fresh);
  fresh.dispose();
  return out;
}

/// An old map bucket is removed on startup. A later lookup must never
/// return to the preferences, even when a section gets another message.
class _MapChoices extends AppState {
  int bucketReads = 0;

  @override
  String choice(String key, String fallback) {
    if (key.startsWith('map_summaries_')) bucketReads++;
    return super.choice(key, fallback);
  }

  @override
  Map<String, String> withPrefix(String prefix) {
    if (prefix.startsWith('map_summaries_')) bucketReads++;
    return super.withPrefix(prefix);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final loader = FontLoader('Inter Variable')..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
    await loader.load();
  });

  setUp(() {
    ListPhone(const []).install();
    Inbox.instance = Inbox.of([]);
    Voice.instance.clearRead();
    LocalAi.instance.debugReset();
    ChatTopics.instance.debugReset();
  });
  tearDown(() async {
    for (final day in [..._Day.going]) {
      day.dispose();
    }
    Inbox.instance = null;
    Buddies.instance = null;
    LocalAi.debugCalls = null;
    LocalAi.instance.debugReset();
    ChatTopics.debugOn = null;
    ChatTopics.instance.debugReset();
    SummarySync.debugInstance = null;
    Words.instance.setForTest('en', const {});
    Voice.instance.own = [];
    Voice.instance.clearHangouts();
    Voice.instance.clearRead();
    await Circles.instance.clear();
  });

  group('rail1: the TL;DR counted again', () {
    testWidgets('spaces: five reactions in one of twelve, 400 messages each and 50 friends', (tester) async {
      final friends = _Friends(50, blocked: ['p3']);
      Buddies.instance = friends;
      final rooms = _spaces(12, 400);
      for (final r in rooms.skip(2)) {
        Voice.instance.markRead(r.channel);
      }
      final day = _Day(app: AppState())..start();
      await tester.pump(TldrDay.settle);
      expect(day.cards, hasLength(12));
      expect(day.cards.first.count, 400 - [for (var i = 0; i < 400; i++) if (i % 12 == 3) i].length, reason: 'nothing of what someone blocked wrote');
      final before = _cards(day);
      var told = 0;
      day.addListener(() => told++);
      friends.byIds = 0;
      TldrDay.debugSpaces = 0;
      TldrDay.debugSignatureEvents = 0;
      SummarySync.debugKeys = 0;
      for (final emoji in ['👍', '🔥', '🎉', '😂', '🙏']) {
        expect(await rooms.first.react(rooms.first.messages.last, emoji), isTrue);
        await tester.pump(TldrDay.settle);
      }
      perf('rail1', 'friends looked for by id (each a walk of 50) over five recounts after a reaction, 12 spaces of 400 messages', friends.byIds, 'look-ups');
      perf('rail1', 'spaces gone through for those five recounts', TldrDay.debugSpaces, 'spaces');
      perf('rail1', 'messages gone through for those five recounts', TldrDay.debugSpaces * 400, 'messages');
      perf('rail1', 'cards\' words hashed (SHA-256) for those five recounts, which change no card', SummarySync.debugKeys, 'hashes');
      expect(friends.byIds, 0, reason: 'the blocked are gathered once for a count');
      expect(TldrDay.debugSpaces, 0, reason: 'a reaction is none of the words a day is made of');
      expect(TldrDay.debugSignatureEvents, 0, reason: 'the events of all twelve spaces are unchanged');
      expect(SummarySync.debugKeys, 0, reason: 'no card says anything new');
      expect(_cards(day), before);
      expect(told, 0, reason: 'a reaction changes no card');
      day.dispose();
    });

    testWidgets('spaces: a message in one of twelve', (tester) async {
      final rooms = _spaces(12, 400);
      for (final r in rooms) {
        Voice.instance.markRead(r.channel);
      }
      final day = _Day(app: AppState())..start();
      await tester.pump(TldrDay.settle);
      TldrDay.debugSpaces = 0;
      TldrDay.debugSignatureEvents = 0;
      SummarySync.debugKeys = 0;
      final room = rooms[4];
      final kept = day.cards.singleWhere((c) => c.key == 'space:${room.channel.seed}').events.first;
      await room.says(HangoutMessage(id: 'new', from: 'p1', name: 'Person 1', text: 'Just in', at: DateTime.now().millisecondsSinceEpoch));
      _heard();
      await tester.pump(TldrDay.settle);
      perf('rail1', 'spaces gone through when a message comes into one of twelve', TldrDay.debugSpaces, 'spaces');
      perf('rail1', 'cards\' words hashed (SHA-256) when a message comes into one of twelve spaces', SummarySync.debugKeys, 'hashes');
      expect(TldrDay.debugSpaces, 1);
      expect(TldrDay.debugSignatureEvents, 401, reason: 'only the changed space needs a new event signature');
      expect(SummarySync.debugKeys, 1);
      expect(day.cards.first.key, 'space:${room.channel.seed}');
      expect(day.cards.first.events.first, same(kept), reason: 'a new message preserves the previous events');
      expect(day.cards.first.lines.last.text, 'Just in');
      expect(day.cards.first.unread, 1);
      day.dispose();
    });

    testWidgets('spaces: whatever changes in one is on its card, as on a day begun afresh', (tester) async {
      final friends = _Friends(50, blocked: ['p3']);
      Buddies.instance = friends;
      var now = DateTime.now();
      final rooms = _spaces(4, 60);
      final circle = Circle(
        seed: '6' * 64,
        owner: '',
        manifest: CircleManifest(owner: '', version: 1, name: 'Night Owls', hue: 'indigo', icon: 'sparkles', spaces: [
          CircleSpace(seed: '6a' * 32, name: 'general', kind: SpaceKind.text),
          CircleSpace(seed: '6b' * 32, name: 'music', kind: SpaceKind.text, order: 1),
        ]),
      );
      await Circles.instance.join(circle);
      final inCircle = [for (final (i, c) in circle.channels.indexed) _room(c, _said(20 + i, 30))];
      final day = _Day(app: AppState(), clock: () => now)..start();
      final home = _Day(app: AppState(), scope: TldrScope.circle(circle), clock: () => now)..start();
      await tester.pump(TldrDay.settle);
      expect(day.cards, hasLength(5));
      expect(home.cards, hasLength(2));
      var told = 0;
      day.addListener(() => told++);
      var was = _cards(day);

      /// [what] happens and the day is counted again: it says what a day begun now would, and [changes] whether that is
      /// anything new.
      Future<void> then(String what, FutureOr<void> Function() does, {bool changes = true}) async {
        await does();
        await tester.pump(TldrDay.settle);
        await tester.pump(TldrDay.settle);
        final now_ = _cards(day);
        expect(now_, _afresh(day, () => now), reason: what);
        expect(_cards(home), _afresh(home, () => now), reason: '$what, in the circle');
        expect(now_ != was, changes, reason: what);
        was = now_;
      }

      final room = rooms[1];
      // Each a moment after the last, so one said after the space was read is unread.
      var moment = 0;
      int at() => now.millisecondsSinceEpoch + ++moment;
      Future<void> come(HangoutRoom r, HangoutMessage m) => r.says(m);

      await then('a message', () => come(room, HangoutMessage(id: 'n1', from: 'p1', name: 'Person 1', text: 'Who has the keys?', at: at())));
      await then('a message in the circle', () => come(inCircle.first, HangoutMessage(id: 'n2', from: 'p1', name: 'Person 1', text: 'Meteor shower at two', at: at())));
      await then('this person\'s own', () async => expect(await room.send('I do'), isTrue));
      await then('an edit', () async => expect(await room.edit(room.messages.last, 'I left them in the car'), isTrue));
      await then('someone else\'s edit', () async {
        await room.holds([for (final m in room.messages) m.id == 'n1' ? m.copyWith(text: 'Who took the keys?', edited: at()) : m]);
      });
      await then('a reaction', () => room.react(room.messages.last, '🔑'), changes: false);
      await then('a deletion', () => room.delete(room.messages.last));
      await then('one written by someone blocked', () => come(room, HangoutMessage(id: 'n3', from: 'p3', name: 'Person 3', text: 'You can\'t hear me', at: at())), changes: false);
      await then('the space read', () => Voice.instance.markRead(room.channel));
      await then('a mention', () => come(room, HangoutMessage(id: 'n4', from: 'p2', name: 'Person 2', text: '@Me are you there?', at: at(), mentions: [Mention(0, 3, _mine.id)])));
      expect(day.cards.first.mention?.text, '@Me are you there?');
      await then('someone blocked', () => friends.put(50, ['p3', 'p2']));
      expect(day.cards.expand((c) => c.lines).any((l) => l.who == 'Person 2'), isFalse);
      await then('and let back in', () => friends.put(50, ['p3']));
      expect(day.cards.expand((c) => c.lines).any((l) => l.who == 'Person 2'), isTrue);
      // Someone who says no name is called what this device knows them by, which nothing here tells of changing.
      await then('one with no name on it', () => come(rooms[2], HangoutMessage(id: 'n5', from: 'f7', name: '', text: 'Guess who', at: at())));
      expect(day.cards.expand((c) => c.lines).any((l) => l.who == 'Friend 7'), isTrue);
      await then('and its writer renamed', () {
        friends.all = [for (final b in friends.all) b.id == 'f7' ? const Buddy(username: 'friend7', id: 'f7', key: '', name: 'Sam') : b];
        _heard();
      });
      expect(day.cards.expand((c) => c.lines).any((l) => l.who == 'Sam'), isTrue);
      // A mention by the username this person says, once their other device is known by it.
      await then('a mention of another device of this person\'s', () => come(rooms[3], HangoutMessage(id: 'n6', from: 'p2', name: 'Person 2', text: '@Matt?', at: at(), mentions: const [Mention(0, 5, 'other-device')])));
      expect(day.cards.singleWhere((c) => c.key == 'space:${rooms[3].channel.seed}').mentioned, isFalse);
      await then('which turns out to be theirs', () async {
        rooms[3]
          ..username = 'matt'
          ..sayMe();
        await rooms[3].greets(const HangoutPerson('other-device', name: 'Me', username: 'matt'));
      });
      expect(day.cards.singleWhere((c) => c.key == 'space:${rooms[3].channel.seed}').mentioned, isTrue);
      await then('a space renamed', () => Voice.instance
        ..own = [for (final c in Voice.instance.own) c.seed == room.channel.seed ? c.copyWith(name: 'Keys') : c]
        ..view(null));
      expect(day.cards.any((c) => c.title == 'Keys' && c.events.every((e) => e.space!.name == 'Keys')), isTrue);
      await then('another of their own', () async => expect(await rooms[2].send('Right here'), isTrue));
      // Another language alone is told of by nobody here: it is there with the next message, in every card.
      await then('another language', () async {
        Words.instance.setForTest('fr', const {'You': 'Vous', 'Space': 'Espace'});
        await come(rooms[0], HangoutMessage(id: 'n7', from: 'p1', name: 'Person 1', text: 'Bonjour', at: at()));
      });
      expect(day.cards.expand((c) => c.lines).where((l) => l.mine).map((l) => l.who).toSet(), {'Vous'});
      expect(day.cards.where((c) => c.key.startsWith('space:')).map((c) => c.where).toSet(), {'Espace'});
      await then('and back', () {
        Words.instance.setForTest('en', const {});
        come(rooms[0], HangoutMessage(id: 'n8', from: 'p1', name: 'Person 1', text: 'Hello', at: at()));
      });
      expect(day.cards.expand((c) => c.lines).where((l) => l.mine).map((l) => l.who).toSet(), {'You'});
      // The day moves on: what is older than it goes, a line at a time, with nothing said by anyone.
      await then('twenty minutes on', () {
        now = now.add(TldrDay.span - const Duration(minutes: 20));
        _heard();
      });
      await then('ten more', () {
        now = now.add(const Duration(minutes: 10));
        _heard();
      });
      await then('a whole day on: only what is unread', () {
        now = now.add(TldrDay.span);
        _heard();
      });
      await then('and that read', () {
        for (final r in rooms) {
          Voice.instance.markRead(r.channel);
        }
      });
      await then('back to today', () {
        now = DateTime.now();
        _heard();
      });
      // The same space held anew, as after the relay is changed: what the old room held is gone with it.
      await then('another room for the same space', () {
        _room(Voice.instance.own[1], [HangoutMessage(id: 'x1', from: 'p1', name: 'Person 1', text: 'A new start', at: at())]);
        _heard();
      });
      await then('and none held', () {
        Voice.instance.clearHangouts();
        _heard();
      });
      expect(told, greaterThan(0));
      day.dispose();
      home.dispose();
    });

    testWidgets('networks: ten messages in one chat of forty, 100 messages each', (tester) async {
      final busy = _Busy();
      Inbox.instance = Inbox.of([busy]);
      final day = _Day(app: AppState())..start();
      await tester.pump(TldrDay.settle);
      expect(day.cards, hasLength(40));
      busy.reads = 0;
      TldrDay.debugChats = 0;
      SummarySync.debugKeys = 0;
      for (var i = 0; i < 10; i++) {
        busy.come('c7', 'New message $i');
        await tester.pump(TldrDay.settle);
        expect(day.cards.first.lines.last.text, 'New message $i');
      }
      perf('rail1', 'chats asked for their messages over ten recounts, each after a message in one chat of 40', busy.reads, 'calls');
      perf('rail1', 'chats whose cards were made again over those ten recounts', TldrDay.debugChats, 'chats');
      perf('rail1', 'cards\' words hashed (SHA-256) over those ten recounts', SummarySync.debugKeys, 'hashes');
      expect(busy.reads, 10, reason: 'the one chat each message came into');
      expect(TldrDay.debugChats, 10);
      expect(SummarySync.debugKeys, 10);
      expect(day.cards.first.unread, 10);
      expect(_cards(day), _afresh(day, DateTime.now));
      // Another network's word, or a word of this one's that is of no chat's messages.
      busy.reads = TldrDay.debugChats = SummarySync.debugKeys = 0;
      for (var i = 0; i < 5; i++) {
        _heard();
        await tester.pump(TldrDay.settle);
      }
      perf('rail1', 'chats asked for their messages over five recounts that something other than the network called for', busy.reads, 'calls');
      expect(busy.reads, 0);
      busy.reads = TldrDay.debugChats = SummarySync.debugKeys = 0;
      for (var i = 0; i < 5; i++) {
        busy.said();
        await tester.pump(TldrDay.settle);
      }
      perf('rail1', 'chats asked for their messages over five recounts after a word from the network that is of no one chat', busy.reads, 'calls');
      perf('rail1', 'chats whose cards were made again over those five recounts', TldrDay.debugChats, 'chats');
      // Each is looked at every time. The first time it is found that the network keeps its messages as it made them.
      expect(busy.reads, 200);
      expect(TldrDay.debugChats, lessThanOrEqualTo(40));
      expect(_cards(day), _afresh(day, DateTime.now));
      day.dispose();
    });

    testWidgets('networks: whatever changes in a chat is on its card, as on a day begun afresh', (tester) async {
      var now = DateTime.now();
      final busy = _Busy(chats: 8, each: 40, now: now), other = _Many(now);
      Inbox.instance = Inbox.of([busy, other]);
      final heard = (busy.heard, other.heard);
      final day = _Day(app: AppState(), clock: () => now)..start();
      final work = _Day(app: AppState(), scope: TldrScope.workspace(other, other.workspaces.single), clock: () => now)..start();
      await tester.pump(TldrDay.settle);
      expect(day.cards, hasLength(9));
      expect(work.cards, hasLength(1));
      var was = _cards(day);

      Future<void> then(String what, void Function() does, {bool changes = true, bool toWork = true, Duration after = Duration.zero}) async {
        does();
        await tester.pump(TldrDay.settle);
        await tester.pump(TldrDay.settle);
        if (after > Duration.zero) await tester.pump(after);
        final now_ = _cards(day);
        expect(now_, _afresh(day, () => now), reason: what);
        if (toWork) expect(_cards(work), _afresh(work, () => now), reason: '$what, in the workspace');
        expect(now_ != was, changes, reason: what);
        was = now_;
      }

      Iterable<TldrLine> lines(String chat) => day.cards.where((c) => c.key == 'net:busy:$chat').expand((c) => c.lines);

      await then('a message', () => busy.come('c1', 'Are the photos ready?', at: now));
      await then('an edit', () {
        busy.held['c1'] = [for (final m in busy.held['c1']!) m.id == '1-35' ? InboxMessage(id: m.id, text: 'Edited since', senderId: m.senderId, date: m.date, mine: m.mine, edited: true) : m];
        busy.notifyChat('c1');
      });
      expect(lines('c1').any((l) => l.text == 'Edited since'), isTrue);
      await then('a deletion', () {
        busy.held['c1'] = [for (final m in busy.held['c1']!) if (m.id != '1-35') m];
        busy.notifyChat('c1');
      });
      await then('the network told as a whole', () {
        busy.held['c2'] = [...busy.held['c2']!.skip(5)];
        busy.said();
      });
      await then('a chat read', () => unawaited(busy.markRead('c1')));
      await then('a mention', () => busy.come('c3', '@me?', mentioned: true, at: now));
      expect(day.cards.first.mention?.text, '@me?');
      await then('a message kept off this device', () {
        busy.setLocal('deleted_msg_c3', busy.held['c3']!.last.id, true);
        busy.said();
      });
      await then('a writer blocked', () => unawaited(busy.block('u2', name: 'User 2')));
      expect(lines('c1').any((l) => l.who == 'User 2'), isFalse);
      await then('and let back in', () => unawaited(busy.block('u2', name: 'User 2', on: false)));
      expect(lines('c1').any((l) => l.who == 'User 2'), isTrue);
      // What the network says of no chat, or of another one, counts at the next look all the same.
      await then('one kept off this device without a word', () {
        busy.setLocal('deleted_msg_c2', busy.held['c2']!.last.id, true);
        busy.come('c6', 'Elsewhere', at: now);
      });
      expect(lines('c2').any((l) => l.text == busy.held['c2']!.last.text), isFalse);
      await then('a writer blocked without a word', () {
        busy.keepBlocked('u2', name: 'User 2');
        busy.come('c6', 'Elsewhere again', at: now);
      });
      expect(lines('c1').any((l) => l.who == 'User 2'), isFalse);
      await then('and let back in without one', () {
        busy.keepBlocked('u2', name: 'User 2', on: false);
        busy.come('c6', 'And again', at: now);
      });
      expect(lines('c1').any((l) => l.who == 'User 2'), isTrue);
      await then('a chat with another name and picture, told of another chat', () {
        busy.row('c1', title: 'Photos', avatar: '/tmp/new.png');
        busy.come('c6', 'Elsewhere once more', at: now);
      });
      expect(day.cards.singleWhere((c) => c.key == 'net:busy:c1').people.single.photo, '/tmp/new.png');
      await then('a chat renamed', () {
        busy.row('c1', title: 'Pictures');
        busy.notifyChat('c1');
      });
      await then('a chat muted', () {
        busy.row('c4', muted: true);
        busy.notifyChat('c4');
      });
      expect(lines('c4'), isEmpty);
      await then('and no more', () {
        busy.row('c4', muted: false);
        busy.notifyChat('c4');
      });
      expect(lines('c4'), isNotEmpty);
      // A name that comes with a message in one chat is the writer's in every chat, and the network says only the one.
      expect(lines('c5').any((l) => l.who == 'User 3'), isTrue);
      await then('someone renamed by a message of theirs', () {
        busy.names['u3'] = 'Ines';
        busy.come('c1', 'It is me, Ines', from: 'u3', at: now);
      });
      expect(lines('c5').any((l) => l.who == 'User 3'), isFalse);
      expect(lines('c5').any((l) => l.who == 'Ines'), isTrue);
      // Something the network learns and says to nobody is there within the minute, as it always was.
      await then('a name nobody was told of', () => busy.names['u4'] = 'Omar', after: TldrDay.every);
      expect(lines('c5').any((l) => l.who == 'Omar'), isTrue);
      await then('another language', () async {
        Words.instance.setForTest('fr', const {'You': 'Vous'});
        busy.come('c6', 'Bonjour', at: now);
        other.come('c0', 'Salut', at: now);
      });
      expect(lines('c5').where((l) => l.mine).map((l) => l.who).toSet(), {'Vous'});
      await then('and back', () {
        Words.instance.setForTest('en', const {});
        busy.come('c6', 'Hello', at: now);
        other.come('c0', 'Hi', at: now);
      });
      expect(lines('c5').where((l) => l.mine).map((l) => l.who).toSet(), {'You'});
      expect(day.cards.singleWhere((c) => c.networkId == 'slack').events.any((e) => e.tagged), isFalse);
      await then('the workspace\'s own id, told of another network', () {
        other.me = 'u5';
        busy.come('c6', 'Are you five?', at: now);
      }, toWork: false);
      expect(day.cards.singleWhere((c) => c.networkId == 'slack').events.any((e) => e.tagged), isTrue);
      expect(day.cards.singleWhere((c) => c.networkId == 'slack').mentioned, isFalse);
      await then('a mention the channel counts, told of another network', () {
        other.channel = const WorkspaceChannel(chatId: 'c0', name: 'general', member: true, unread: 1, mentions: 1);
        busy.come('c6', 'Have you seen it?', at: now);
      }, toWork: false);
      expect(day.cards.singleWhere((c) => c.networkId == 'slack').mentioned, isTrue);
      // One that changes the list it hands out, rather than hand out another, and says only that something changed.
      await then('a list with one more in it', () {
        other.held['c0']!.add(InboxMessage(id: 'more', text: 'One more', senderId: 'u1', date: now, mine: false));
        other.row('c0', date: now, unread: 1);
        other.said();
      });
      expect(work.cards.single.lines.last.text, 'One more');
      await then('a list with another in one\'s place', () {
        other.held['c0']!.last = InboxMessage(id: 'more', text: 'One more, edited', senderId: 'u1', date: now, mine: false, edited: true);
        other.said();
      });
      expect(work.cards.single.lines.last.text, 'One more, edited');
      await then('a reply in a thread', () {
        other.held['c0']!.add(InboxMessage(id: 'reply', text: 'In the thread', senderId: 'u1', date: now, mine: false, thread: 'at-u5', unreadReply: true));
        other.row('c0', date: now, unread: 2);
        other.notifyChat('c0');
      });
      expect(work.cards, hasLength(2));
      expect(work.cards.map((c) => c.lines.last.text), unorderedEquals(['In the thread', 'One more, edited']));
      expect(work.cards.expand((c) => c.events).any((e) => e.tagged), isTrue);
      await then('and the thread read', () {
        other.held['c0']!.last = InboxMessage(id: 'reply', text: 'In the thread', senderId: 'u1', date: now, mine: false, thread: 'at-u5');
        other.row('c0', unread: 1);
        other.notifyChat('c0');
      });
      await then('a day less twenty minutes on', () {
        now = now.add(TldrDay.span - const Duration(minutes: 20));
        busy.come('c6', 'Still here', at: now);
      });
      await then('ten more minutes', () {
        now = now.add(const Duration(minutes: 10));
        busy.come('c6', 'And here', at: now);
      });
      await then('a whole day', () {
        now = now.add(TldrDay.span);
        busy.come('c6', 'Good morning', at: now);
      }, after: TldrDay.every);
      await then('back to today', () {
        now = DateTime.now();
        busy.come('c0', 'Welcome back', at: now);
      }, after: TldrDay.every);
      await then('the network signed out', () {
        busy.state = InboxState.signedOut;
        busy.said();
      });
      expect(day.cards.where((c) => c.networkId == 'busy'), isEmpty);
      await then('and in again', () {
        busy.state = InboxState.ready;
        busy.said();
      });
      expect(day.cards.where((c) => c.networkId == 'busy'), isNotEmpty);
      day.dispose();
      work.dispose();
      // Nothing is left listening to a network whose day is over.
      expect((busy.heard, other.heard), heard);
    });

    testWidgets('networks: a chat with nothing left but its first message', (tester) async {
      final busy = _Busy(chats: 2, each: 3);
      Inbox.instance = Inbox.of([busy]);
      final day = _Day(app: AppState())..start();
      await tester.pump(TldrDay.settle);
      Iterable<String> lines(String chat) => day.cards.where((c) => c.key == 'net:busy:$chat').expand((c) => c.lines).map((l) => l.text);
      expect(lines('c0'), hasLength(3));

      /// [messages] are all that is left of [chat], whose row is as it was until the network lists its chats again.
      Future<void> left(String chat, Iterable<InboxMessage> messages) async {
        busy.held[chat] = messages.toList();
        busy.notifyChat(chat);
        await tester.pump(TldrDay.settle);
        expect(lines(chat), [for (final m in busy.held[chat]!) m.text]);
        expect(_cards(day), _afresh(day, DateTime.now));
      }

      await left('c0', busy.held['c0']!.take(1));
      // And where the one that stays was not the first when the chat was last read.
      await left('c1', busy.held['c1']!.skip(1));
      await left('c1', busy.held['c1']!.take(1));
      day.dispose();
    });

    test('networks: five messages in one Slack conversation of forty, 100 messages each', () async {
      final dir = Directory.systemTemp.createTempSync('perf-audit6-tldr');
      addTearDown(() => dir.deleteSync(recursive: true));
      final start = DateTime.now().subtract(const Duration(hours: 3)).millisecondsSinceEpoch;
      final link = helper.FakeHelper()..linked = true;
      link.answer = (r) => switch (r['op']) {
            'workspaces' => [
                {'id': 'T1', 'name': 'Acme', 'domain': 'acme', 'url': 'https://acme.slack.com/', 'me': 'U1', 'my_name': 'Matt', 'connected': true},
              ],
            'chats' => [
                for (var c = 0; c < 40; c++) {'id': 'T1-D$c', 'title': 'Person $c', 'group': false, 'team': 'T1', 'kind': 'dm', 'unread': 0, 'last': start + c * 1000},
              ],
            _ => null,
          };
      final slack = _Slack(link, dir.path);
      await slack.start(AppState());
      await helper.settle();
      Map<String, Object?> message(int c, int m, {bool mine = true}) => {
            'ev': 'message', 'chat': 'T1-D$c', 'group': false, 'id': '${start ~/ 1000 + c}.${'$m'.padLeft(6, '0')}', 'from': mine ? 'U1' : 'U${10 + c}', 'name': mine ? 'Matt' : 'Person $c', 'mine': mine, //
            'ts': start + c * 1000 + m * 60000, 'text': 'Message $m of chat $c, with a few more words to make it a line.', 'media': const <Object?>[],
          };
      for (var c = 0; c < 40; c++) {
        for (var m = 0; m < 100; m++) {
          link.event(message(c, m));
        }
      }
      await helper.settle();
      Inbox.instance = Inbox.of([slack]);
      final day = _Day(app: AppState())..start();
      expect(day.cards, hasLength(40));
      Future<void> settled() => Future<void>.delayed(TldrDay.settle + const Duration(milliseconds: 150));
      await settled();
      slack.reads = slack.made = 0;
      SummarySync.debugKeys = 0;
      for (var i = 0; i < 5; i++) {
        link.event(message(7, 100 + i, mine: false));
        await settled();
        expect(day.cards.first.title, 'Person 7');
        expect(day.cards.first.unread, i + 1);
        expect(day.cards.first.lines.last.text, contains('Message ${100 + i} of chat 7'));
      }
      perf('rail1', 'Slack: messages made for five recounts, each after a message in one conversation of 40', slack.made, 'messages');
      perf('rail1', 'Slack: conversations asked for their messages over those five recounts', slack.reads, 'calls');
      perf('rail1', 'Slack: cards\' words hashed (SHA-256) over those five recounts', SummarySync.debugKeys, 'hashes');
      expect(slack.reads, 5);
      expect(slack.made, 101 + 102 + 103 + 104 + 105);
      expect(SummarySync.debugKeys, 5);
      expect(_cards(day), _afresh(day, DateTime.now));
      day.dispose();
      slack.dispose();
    });

    testWidgets('in the app\'s own window, on Home', (tester) async {
      final busy = _Busy(each: 60);
      Inbox.instance = Inbox.of([busy]);
      Buddies.instance = _Friends(50);
      final rooms = _spaces(12, 100);
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, const AppShell(), AppState(), size: const Size(1400, 900), platform: 'desktop');
      await settle(tester);
      await settle(tester);
      expect(find.byType(TldrDashboard), findsOneWidget);
      Future<void> passes() async {
        for (var f = 0; f < 16; f++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      await passes();
      TldrDay.debugSpaces = TldrDay.debugChats = SummarySync.debugKeys = 0;
      for (var i = 0; i < 5; i++) {
        rooms[2].react(rooms[2].messages.last, ['👍', '🔥', '🎉', '😂', '🙏'][i]);
        await passes();
      }
      perf('rail1', 'app window: spaces gone through for five reactions in one of 12', TldrDay.debugSpaces, 'spaces');
      perf('rail1', 'app window: network chats gone through for those five reactions', TldrDay.debugChats, 'chats');
      perf('rail1', 'app window: cards\' words hashed (SHA-256) for those five reactions', SummarySync.debugKeys, 'hashes');
      expect((TldrDay.debugSpaces, TldrDay.debugChats, SummarySync.debugKeys), (0, 0, 0));
      TldrDay.debugSpaces = TldrDay.debugChats = SummarySync.debugKeys = 0;
      for (var i = 0; i < 5; i++) {
        busy.come('c5', 'Word $i in the window');
        await passes();
      }
      perf('rail1', 'app window: network chats gone through for five messages in one chat of 40', TldrDay.debugChats, 'chats');
      perf('rail1', 'app window: spaces gone through for those five messages', TldrDay.debugSpaces, 'spaces');
      perf('rail1', 'app window: cards\' words hashed (SHA-256) for those five messages', SummarySync.debugKeys, 'hashes');
      expect((TldrDay.debugSpaces, TldrDay.debugChats, SummarySync.debugKeys), (0, 5, 5));
      expect(find.descendant(of: find.byType(TldrDashboard), matching: find.textContaining('Word 4 in the window', findRichText: true)), findsWidgets);
    });

    test('how long a recount takes', () async {
      Buddies.instance = _Friends(50);
      final rooms = _spaces(20, 2000);
      await pumpEventQueue();
      for (final r in rooms) {
        Voice.instance.markRead(r.channel);
      }
      final day = _Day(app: AppState())..start();
      expect(day.cards, hasLength(20));
      // Nothing to mark: the count alone.
      Future<void> count() => day.markRead(const []);
      Future<double> each(FutureOr<void> Function(int i) change) async {
        final took = <int>[];
        for (var i = 0; i < 25; i++) {
          await change(i);
          final watch = Stopwatch()..start();
          await count();
          // The first few are the compiler's.
          if (i >= 5) took.add(watch.elapsedMicroseconds);
        }
        return _median(took);
      }

      final room = rooms[4];
      perf('rail1', 'noisy timing, median of 20: a recount after a message in one of 20 spaces of 2,000, 50 friends', await each((i) async {
        await room.says(HangoutMessage(id: 'new-$i', from: 'p1', name: 'Person 1', text: 'Just in $i', at: DateTime.now().millisecondsSinceEpoch));
      }), 'ms');
      expect(day.cards.first.lines.last.text, 'Just in 24');
      day.dispose();
      Voice.instance.own = [];
      Voice.instance.clearHangouts();
      final busy = _Busy();
      Inbox.instance = Inbox.of([busy]);
      final chats = _Day(app: AppState())..start();
      Future<double> eachChat() async {
        final took = <int>[];
        for (var i = 0; i < 25; i++) {
          busy.come('c7', 'Just in $i');
          final watch = Stopwatch()..start();
          await chats.markRead(const []);
          if (i >= 5) took.add(watch.elapsedMicroseconds);
        }
        return _median(took);
      }

      perf('rail1', 'noisy timing, median of 20: a recount after a message in one of a network\'s 40 chats of 100', await eachChat(), 'ms');
      expect(chats.cards.first.lines.last.text, 'Just in 24');
      chats.dispose();
    });
  });

  group('rail3: the chat map\'s sections', () {
    final now = DateTime(2026, 12, 13, 20).millisecondsSinceEpoch;
    const bits = [
      'did anyone look at the build that failed on the relay last night', 'the cabin is booked for the weekend, who drives', 'I can bring the projector and two chairs', 'where should we park the van?', //
      'near the lake, there is a small gravel lot by the boathouse', 'the invoice went out this morning', 'fine by me', 'can you send me the address again?', 'yes, one second', 'Maya has the keys and the spare charger in her backpack',
    ];
    const who = [('maya', 'Maya Chen'), ('sam', 'Sam Okafor'), ('me', 'You')];

    /// The message numbered [i] of a chat, the oldest 0, made as a chat makes its marks: new each time it is built.
    RailMark mark(int i, {String? text, bool summarize = true}) =>
        RailMark(id: 'm$i', at: now + i * 45 * 1000, who: who[i % 3].$1, mine: i % 3 == 2, name: who[i % 3].$2, text: text ?? '${bits[i * 7 % bits.length]} $i', summarize: summarize);
    List<RailMark> chat(int n, {Map<int, RailMark> but = const {}}) => [for (var i = n - 1; i >= 0; i--) but[i] ?? mark(i)];

    /// What the map is made of, as words to compare.
    String map(List<RailMark> marks) {
      final sections = ChatTopics.sectionsOf(marks);
      return [
        for (final s in sections) '${s.oldest}-${s.newest} ${s.count} #${s.group}',
        for (final c in ChatTopics.chunksOf(marks, sections: sections)) c.key,
      ].join('\n');
    }

    /// The same with nothing kept from before.
    String afresh(List<RailMark> marks) {
      ChatTopics.instance.debugReset();
      return map(marks);
    }

    for (final held in [400, 3000]) {
      test('a message comes into a chat of $held', () {
        map(chat(held));
        ChatTopics.debugWordPasses = ChatTopics.debugQuestionPasses = 0;
        final next = chat(held + 1);
        final sections = map(next);
        perf('rail3', 'messages gone through for their words when one comes into a chat of $held', ChatTopics.debugWordPasses, 'messages');
        perf('rail3', 'looks for a question at a message\'s end when one comes into a chat of $held', ChatTopics.debugQuestionPasses, 'looks');
        expect(ChatTopics.debugWordPasses, lessThan(10));
        expect(ChatTopics.debugQuestionPasses, lessThan(10));
        expect(sections, afresh(next));
        // One in the middle is edited.
        map(next);
        ChatTopics.debugWordPasses = ChatTopics.debugQuestionPasses = 0;
        final edited = chat(held + 1, but: {held - 100: mark(held - 100, text: 'where did the boathouse key go, does anyone know?')});
        final after = map(edited);
        perf('rail3', 'messages gone through for their words when one of $held is edited', ChatTopics.debugWordPasses, 'messages');
        perf('rail3', 'looks for a question at a message\'s end when one of $held is edited', ChatTopics.debugQuestionPasses, 'looks');
        expect(ChatTopics.debugWordPasses, lessThan(10));
        expect(ChatTopics.debugQuestionPasses, lessThan(10));
        expect(after, afresh(edited));
        expect(after, isNot(sections));
      });
    }

    test('the same map whatever was looked at before', () {
      // One chat after another, more messages than are kept between them, then the first again.
      final chats = [for (final n in [40, 400, 900, 1400, 1900, 2600, 3200, 41, 12000, 400]) chat(n)];
      final fresh = [for (final c in chats) afresh(c)];
      ChatTopics.instance.debugReset();
      for (var round = 0; round < 3; round++) {
        for (final (i, c) in chats.indexed) {
          expect(map(c), fresh[i], reason: 'chat $i, round $round');
        }
      }
      // The same words from someone blocked are no words, and are words again once they are let back in.
      final talk = chat(60), blocked = chat(60, but: {for (var i = 30; i < 60; i += 3) i: mark(i, summarize: false)});
      final said = afresh(talk), without = afresh(blocked);
      expect(without, isNot(said));
      ChatTopics.instance.debugReset();
      expect(map(talk), said);
      expect(map(blocked), without);
      expect(map(talk), said);
      // Long ones are told by their end as well as by their beginning.
      final long = 'the boathouse and the van and the lake ' * 12;
      final asks = chat(60, but: {40: mark(40, text: '$long?')}), says = chat(60, but: {40: mark(40, text: '$long.')});
      final asked = afresh(asks), stated = afresh(says);
      ChatTopics.instance.debugReset();
      expect(map(asks), asked);
      expect(map(says), stated);
    });

    testWidgets('in the app\'s own window, in a space with 300 messages', (tester) async {
      ChatTopics.debugOn = () => true;
      LocalAi.debugCalls = (method, args) async => null;
      final circle = Circle(
        seed: '7' * 64,
        owner: NetCrypto.hex(_mine.public),
        manifest: CircleManifest(owner: NetCrypto.hex(_mine.public), version: 1, name: 'Night Owls', hue: 'indigo', icon: 'sparkles', spaces: [CircleSpace(seed: '7a' * 32, name: 'general', kind: SpaceKind.text)]),
      );
      await Circles.instance.join(circle);
      final room = _room(circle.channels.single, _said(0, 300));
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, const AppShell(), AppState(), size: const Size(1400, 900), platform: 'desktop');
      AppShellState.live!.openCircle(circle);
      await settle(tester);
      await settle(tester);
      expect(find.byType(HangoutChat), findsOneWidget);
      expect(find.byType(ChatRail), findsWidgets);
      ChatTopics.debugWordPasses = ChatTopics.debugQuestionPasses = 0;
      for (var i = 0; i < 5; i++) {
        await room.says(HangoutMessage(id: 'new-$i', from: 'p$i', name: 'Person $i', text: 'Another word $i on the boathouse', at: DateTime.now().millisecondsSinceEpoch));
        _tells(room);
        await settle(tester);
      }
      expect(find.textContaining('Another word 4 on the boathouse', findRichText: true), findsWidgets);
      perf('rail3', 'app window: messages gone through for their words over five that come into an open space of 300', ChatTopics.debugWordPasses, 'messages');
      perf('rail3', 'app window: looks for a question at a message\'s end over those five', ChatTopics.debugQuestionPasses, 'looks');
      expect(ChatTopics.debugWordPasses, lessThan(20));
      expect(ChatTopics.debugQuestionPasses, lessThan(20));
      ChatTopics.instance.debugReset();
    });

    test('how long the map takes', () async {
      var n = 5000;
      final texts = <String, List<RailMark> Function(int n)>{
        'short messages': chat,
        'messages of 800 letters': (n) => [for (final m in chat(n)) RailMark(id: m.id, at: m.at, who: m.who, mine: m.mine, name: m.name, text: '${m.text} ' * 14)],
      };
      for (final kind in texts.entries) {
        final marks = [for (var i = 0; i < 40; i++) kind.value(n++)];
        perf('rail3', 'noisy timing, median of 40: the lines, sections and pieces of 5,000 ${kind.key} as one more comes', await _timed(40, (i) {
          ChatRail.ticksOf(marks[i], marks[i].length);
          ChatTopics.chunksOf(marks[i], sections: ChatTopics.sectionsOf(marks[i]));
        }), 'ms');
      }
    });
  });

  group('rail4: the chat map\'s kept summaries', () {
    /// [n] whole sections of a chat, each about 3 KB as the model reads it.
    List<TopicChunk> sections(int n, {String tag = ''}) => [
          for (var i = 0; i < n; i++)
            TopicChunk(
              worthSummarizing: true,
              section: ChatSection(oldest: i * 18 + 17, newest: i * 18, count: 18, group: i),
              said: [for (var k = 17; k >= 0; k--) i * 18 + k],
              lines: [for (var k = 0; k < 18; k++) 'Person ${k % 4}: message $k of section $i$tag, ${'with words enough to make it as long as people write ' * 3}'].join('\n'),
            ),
        ];

    const map = SummaryKind.chatMap;
    String digest(String lines) => sha256.convert(utf8.encode(jsonEncode([
      'recap-v1', map.name, lines, if (SummaryLanguage.code.isNotEmpty) SummaryLanguage.code,
    ]))).toString();

    Future<SummarySync> open(AppState app, {WidgetTester? tester}) async {
      final storage = tester == null ? await summaryStorage() : (await tester.runAsync(summaryStorage))!;
      final sync = SummarySync(desktop: true, account: () => 'account', send: (_) async => false, host: storage);
      SummarySync.debugInstance = sync;
      addTearDown(() {
        if (identical(SummarySync.debugInstance, sync)) SummarySync.debugInstance = null;
        sync.dispose();
      });
      sync.start(app);
      await sync.settled;
      return sync;
    }

    /// As many unrelated summaries as the old sixteen buckets held. The
    /// eviction test fills all 2,000 places in the account database.
    Future<List<String>> populate(SummarySync sync, {int count = 512}) async {
      final keys = <String>[];
      for (var i = 0; i < count; i++) {
        final key = SummarySync.key(map, 'Sam: Where do we meet for event $i?');
        keys.add(key);
        sync.save(map, key, 'What section $i of another chat was about, in a sentence or two of a usual length.');
        if (i % 100 == 99) await sync.settled;
      }
      await sync.settled;
      expect(keys.where((k) => sync.cached(map, k) != null), hasLength(count));
      return keys;
    }

    void silent() {
      ChatTopics.debugOn = () => true;
      LocalAi.debugCalls = (method, args) => Completer<String?>().future;
    }

    testWidgets('thirty sections with no summary yet, asked about five times', (tester) async {
      silent();
      final app = _MapChoices(), chunks = sections(30);
      final sync = await open(app, tester: tester);
      await populate(sync);
      expect(chunks.first.lines.length, inInclusiveRange(2800, 4000));
      final asks = <(int, int)>[];
      for (var i = 0; i < 5; i++) {
        SummarySync.debugKeys = app.bucketReads = 0;
        ChatTopics.instance.ask('dm', const [], chunks: chunks, app: app);
        asks.add((SummarySync.debugKeys, app.bucketReads));
      }
      perf('rail4', 'sections hashed (SHA-256, 3 KB each) the first time a map of 30 is asked about', asks.first.$1, 'hashes');
      perf('rail4', 'old preference buckets read that first time', asks.first.$2, 'reads');
      perf('rail4', 'sections hashed over the next four times', asks.skip(1).fold(0, (n, a) => n + a.$1), 'hashes');
      perf('rail4', 'old preference buckets read over the next four times', asks.skip(1).fold(0, (n, a) => n + a.$2), 'reads');
      expect(asks.first, (30, 0), reason: 'one key for each new section, shared by local and desktop lookups');
      expect(asks.skip(1), everyElement((0, 0)));
      // One message more: the last section alone is another.
      SummarySync.debugKeys = app.bucketReads = 0;
      ChatTopics.instance.ask('dm', const [], chunks: [...chunks.take(29), sections(30, tag: ' and one more').last], app: app);
      perf('rail4', 'sections hashed when a message comes into the last of the 30', SummarySync.debugKeys, 'hashes');
      perf('rail4', 'old preference buckets read when a message comes into the last of the 30', app.bucketReads, 'reads');
      expect((SummarySync.debugKeys, app.bucketReads), (1, 0));
      ChatTopics.instance.debugReset();
    });

    testWidgets('a kept section follows its transcript, account database, language and model', (tester) async {
      silent();
      final app = AppState(), chunks = sections(6), topics = ChatTopics.instance;
      final lines = chunks[2].lines;
      final oldClock = AppCore.clock;
      var now = DateTime.now();
      AppCore.clock = () => now;
      addTearDown(() => AppCore.clock = oldClock);
      Qwen.instance.debugReset();
      addTearDown(Qwen.instance.debugReset);
      SummaryLanguage.bind(app);
      final key = digest(lines);
      final oldKey = sha256.convert(utf8.encode(jsonEncode(['chatMap-v3', 'system', 'dm', lines]))).toString();
      final legacy = 'map_summaries_${oldKey[0]}';
      app.keep(legacy, jsonEncode({oldKey: 'Old preferences'}));
      final sync = await open(app, tester: tester);
      expect(app.choice(legacy, 'missing'), isEmpty);
      expect(SummarySync.key(map, lines), key);
      final old = await populate(sync, count: 2000);
      now = now.add(const Duration(seconds: 1));
      List<String> shown(String chat) {
        topics.ask(chat, const [], chunks: chunks, app: app);
        return [for (final t in topics.topicsFor(chat, const [], chunks: chunks)) t.label];
      }

      expect(shown('dm'), isEmpty);
      ChatMapStore.saveSummary(app, 'dm', lines, 'The boat leaves at nine');
      await sync.settled;
      expect(shown('dm'), ['The boat leaves at nine']);
      expect(shown('other'), ['The boat leaves at nine'], reason: 'the same transcript shares one answer');
      expect(ChatMapStore.summary(app, 'dm', '$lines edited'), isNull);
      expect(sync.cached(map, key), 'The boat leaves at nine');
      expect(sync.cached(SummaryKind.tldr, key), isNull);
      // All earlier rows have one timestamp. Digest order breaks that tie.
      old.sort();
      expect(sync.cached(map, old.first), isNull);
      expect(old.skip(1).where((k) => sync.cached(map, k) != null), hasLength(1999));
      ChatMapStore.saveSummary(app, 'dm', lines, 'The boat leaves at ten');
      await sync.settled;
      expect(ChatMapStore.summary(app, 'dm', lines), 'The boat leaves at ten');
      expect(old.skip(1).where((k) => sync.cached(map, k) != null), hasLength(1999));

      // An external write to the account store survives a new read. A
      // damaged preference bucket cannot replace the verified answer.
      sync.save(map, key, 'From elsewhere');
      await sync.settled;
      app.keep(legacy, 'damaged');
      sync.reset();
      await sync.settled;
      expect(ChatMapStore.summary(app, 'dm', lines), 'From elsewhere');
      sync.save(map, key, ' ' * 64);
      sync.save(map, key, 'x' * 2049);
      await sync.settled;
      expect(ChatMapStore.summary(app, 'dm', lines), 'From elsewhere');
      ChatMapStore.saveSummary(app, 'dm', lines, 'Mended');
      await sync.settled;
      topics.debugReset();
      expect(shown('dm'), ['Mended']);

      // A device with the same account and no received message has no copy.
      final other = AppState();
      final second = await open(other, tester: tester);
      expect(ChatMapStore.summary(other, 'dm', lines), isNull);
      second.stop();
      SummarySync.debugInstance = sync;
      SummaryLanguage.bind(app);
      app.set(SummaryLanguage.key, 'fr');
      await sync.settled;
      expect(SummaryLanguage.code, 'fr');
      expect(digest(lines), isNot(key));
      expect(ChatMapStore.summary(app, 'dm', lines), isNull);
      ChatMapStore.saveSummary(app, 'dm', lines, 'Le bateau part à dix heures');
      await sync.settled;
      expect(sync.cached(map, digest(lines)), 'Le bateau part à dix heures');
      expect(ChatMapStore.summary(app, 'dm', lines), 'Le bateau part à dix heures');
      app.set(SummaryLanguage.key, SummaryLanguage.original);
      await sync.settled;
      expect(ChatMapStore.summary(app, 'dm', lines), 'Mended');
      Qwen.instance.debugReset(state: QwenState.ready, model: QwenModel.qwen25);
      await sync.settled;
      expect(ChatMapStore.summary(app, 'dm', lines), isNull);
      Qwen.instance.debugReset();
      await sync.settled;
      expect(ChatMapStore.summary(app, 'dm', lines), 'Mended');
      topics.debugReset();
    });

    test('what a summary is sent under is what it always was', () {
      final app = AppState();
      SummaryLanguage.bind(app);
      addTearDown(() => app.set(SummaryLanguage.key, SummaryLanguage.original));
      for (final language in [SummaryLanguage.original, 'fr', 'de', 'fr', SummaryLanguage.original]) {
        app.set(SummaryLanguage.key, language);
        for (final kind in SummaryKind.values) {
          for (final lines in ['Sam: Lunch at noon?', 'Sam: Lunch at one?', 'Sam: Lunch at noon?']) {
            final input = ['recap-v1', kind.name, lines, if (kind != SummaryKind.actions && SummaryLanguage.code.isNotEmpty) SummaryLanguage.code];
            expect(SummarySync.key(kind, lines), sha256.convert(utf8.encode(jsonEncode(input))).toString(), reason: '$language ${kind.name}');
          }
        }
      }
    });

    testWidgets('a phone showing its computer\'s summaries of thirty sections', (tester) async {
      silent();
      final desk = AppState(), mobile = AppState(), sent = <Envelope>[];
      final first = (await tester.runAsync(summaryStorage))!, second = (await tester.runAsync(summaryStorage))!;
      final computer = SummarySync(desktop: true, account: () => 'account', host: first, send: (p) async {
        sent.add(p);
        return true;
      })..start(desk);
      final phone = SummarySync(desktop: false, account: () => 'account', host: second,
          send: (_) async => fail('A phone must never send an answer back.'))..start(mobile);
      await phone.settled;
      await computer.settled;
      addTearDown(() {
        phone.dispose();
        computer.dispose();
      });
      desk.setFlag(SummarySync.sendKey, true);
      final chunks = sections(30);
      computer.publish(SummaryKind.chatMap, chunks[3].lines, 'They will meet by the lake');
      await computer.settled;
      await computer.flush();
      phone.heard(Received(const Peer(id: 'account'), sent.single, 'own-live', sealed: true));
      await phone.settled;
      expect(phone.lookup(map, chunks[3].lines), 'They will meet by the lake');
      SummarySync.debugInstance = phone;
      final topics = ChatTopics.instance..ask('dm', const [], chunks: chunks, app: mobile);
      List<String> shown() => [for (final t in topics.topicsFor('dm', const [], chunks: chunks)) t.label];
      final counts = <int>[];
      for (var i = 0; i < 5; i++) {
        SummarySync.debugKeys = 0;
        expect(shown(), ['They will meet by the lake']);
        counts.add(SummarySync.debugKeys);
      }
      perf('rail4', 'phone: sections hashed (SHA-256) each time the map\'s 30 names are looked up', counts.last, 'hashes');
      expect(counts, everyElement(0));
      // Another comes for the next one: shown, though the first look for it found none.
      desk.setFlag(SummarySync.sendKey, true);
      computer.publish(SummaryKind.chatMap, chunks[4].lines, 'The van is full');
      await computer.settled;
      await computer.flush();
      phone.heard(Received(const Peer(id: 'account'), sent.last, 'own-live', sealed: true));
      await phone.settled;
      expect(sent, hasLength(2));
      expect(shown(), ['They will meet by the lake', 'The van is full']);
      // Each kind and language is a key of its own, as it always was.
      String key(SummaryKind kind, String lines) => sha256.convert(utf8.encode(jsonEncode(['recap-v1', kind.name, lines, if (kind != SummaryKind.actions && SummaryLanguage.code.isNotEmpty) SummaryLanguage.code]))).toString();
      SummaryLanguage.bind(mobile);
      for (final language in [SummaryLanguage.original, 'fr', 'de', SummaryLanguage.original]) {
        mobile.set(SummaryLanguage.key, language);
        for (final kind in SummaryKind.values) {
          for (final c in chunks.take(3)) {
            expect(SummarySync.key(kind, c.lines), key(kind, c.lines), reason: '$language ${kind.name}');
          }
        }
      }
      topics.debugReset();
    });

    test('how long the kept summaries take', () async {
      final app = AppState(), chunks = sections(30);
      final sync = await open(app);
      await populate(sync);
      perf('rail4', 'noisy timing, median of 50: 30 sections of 3 KB looked up among the kept summaries', await _timed(60, (_) {
        for (final c in chunks) {
          ChatMapStore.summary(app, 'dm', c.lines);
        }
      }), 'ms');
    });
  });

  group('rail5: looking for a followed topic', () {
    const name = 'Friday show';

    /// [n] spaces of 100 messages: in each of the first five one that is about the show.
    Future<List<HangoutRoom>> talk(WidgetTester tester, int n) async {
      final rooms = _spaces(n, 100);
      await tester.pump();
      for (final (s, r) in rooms.indexed) {
        await r.holds([
          for (final m in r.messages)
            if (m.id == 's$s-${40 + s}' && s < 5) m.copyWith(text: 'Friday show is at the $s gate, 8:15 PM now') else m,
        ]);
      }
      return rooms;
    }

    /// The hits as words to compare: which message, which version of it, what it changes and how well it fits.
    List<String> hits(TopicSuggestions engine) => [for (final h in engine.forTopic(name)) '${h.ref.message} ${h.ref.id} ${h.ref.version} ${h.ref.chat} ${h.before?.version} ${h.flag} ${h.score}'];

    Future<void> scanned(WidgetTester tester) async {
      await tester.pump(const Duration(milliseconds: 220));
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 1));
      }
    }

    Future<(TopicSuggestions, FollowedTopics)> follow(WidgetTester tester, HangoutRoom room) async {
      Net.instance.id = 'this-device';
      addTearDown(() => Net.instance.id = null);
      final app = AppState(), topics = FollowedTopics(app);
      await room.holds([for (final (i, m) in room.messages.indexed) i == 10 ? m.copyWith(text: 'Friday show at the east gate at 7 PM') : m]);
      final seed = TopicSource.inSpace(room.channel, room.messages[10])!;
      expect(await topics.attach(name, seed.ref), isTrue);
      final engine = TopicSuggestions.of(app)..attach();
      addTearDown(engine.detach);
      await scanned(tester);
      return (engine, topics);
    }

    for (final spaces in [5, 10]) {
      testWidgets('three reactions, with $spaces spaces of 100 messages', (tester) async {
        final friends = _Friends(50);
        Buddies.instance = friends;
        final rooms = await talk(tester, spaces);
        final (engine, _) = await follow(tester, rooms.first);
        final found = hits(engine);
        expect(found, hasLength(5));
        FollowedTopics.debugDigests = 0;
        friends.byIds = 0;
        for (final emoji in ['👍', '🔥', '🎉']) {
          expect(await rooms[1].react(rooms[1].messages.last, emoji), isTrue);
          await scanned(tester);
        }
        perf('rail5', 'hashes (SHA-256) made by three looks through $spaces spaces of 100 messages, each after a reaction', FollowedTopics.debugDigests, 'hashes');
        perf('rail5', 'friends looked for by id (each a walk of 50) by those three looks through $spaces spaces', friends.byIds, 'look-ups');
        // What the followed topic itself is named by, however many spaces are gone through.
        expect(FollowedTopics.debugDigests, lessThan(60));
        expect(friends.byIds, lessThan(10));
        expect(hits(engine), found);
      });
    }

    testWidgets('an edit, a deletion, a block and another space are found out as they were', (tester) async {
      final friends = _Friends(50);
      Buddies.instance = friends;
      final rooms = await talk(tester, 6);
      final (engine, topics) = await follow(tester, rooms.first);
      final before = hits(engine);
      expect(before, hasLength(5));
      String at(List<String> list, String message) => list.singleWhere((h) => h.startsWith('$message '));
      // Edited: another version of that message, and the rest as they were.
      await rooms[2].holds([for (final m in rooms[2].messages) m.id == 's2-42' ? m.copyWith(text: 'Friday show is at the back gate, 9 PM now', edited: m.at + 5000) : m]);
      await scanned(tester);
      final edited = hits(engine);
      expect(edited, hasLength(5));
      expect(at(edited, 's2-42'), isNot(at(before, 's2-42')));
      expect(at(edited, 's2-42').split(' ')[1], at(before, 's2-42').split(' ')[1], reason: 'the same message still');
      for (final other in ['s0-40', 's1-41', 's3-43', 's4-44']) {
        expect(at(edited, other), at(before, other));
      }
      // Its writer blocked: gone, and back with the block lifted, the same.
      final writer = rooms[2].messages.singleWhere((m) => m.id == 's2-42').from;
      friends.put(50, [writer]);
      await scanned(tester);
      expect(hits(engine).any((h) => h.startsWith('s2-42 ')), isFalse);
      friends.put(50, const []);
      await scanned(tester);
      expect(hits(engine), edited);
      // Deleted.
      await rooms[3].holds([for (final m in rooms[3].messages) if (m.id != 's3-43') m]);
      await scanned(tester);
      expect(hits(engine).map((h) => h.split(' ').first), isNot(contains('s3-43')));
      expect(hits(engine), hasLength(4));
      // The very same message object in another space is another message there: nothing of one is taken for the other.
      final moved = rooms[4].messages.singleWhere((m) => m.id == 's4-44');
      final here = TopicSource.inSpace(rooms[4].channel, moved)!.ref, there = TopicSource.inSpace(rooms[5].channel, moved)!.ref;
      expect(there.chat, rooms[5].channel.chatRoom);
      expect(there.id, isNot(here.id));
      expect(there.version, isNot(here.version));
      expect(TopicSource.inSpace(rooms[4].channel, moved)!.ref.version, here.version);
      // What the references are made of is what it always was: they are kept on disk.
      String digest(List<Object?> values) => sha256.convert(utf8.encode(jsonEncode(values))).toString();
      final c = rooms[4].channel;
      expect(here.scope, digest([c.room, moved.from]));
      expect(here.revision, digest([c.room, moved.from, moved.text, moved.edited]));
      expect(here.id, digest(['space', here.scope, c.chatRoom, moved.id, moved.at]));
      expect(here.version, digest([here.id, here.revision]));
      // Whoever this account is: another's topics are not looked for.
      expect(FollowedTopics.owner, digest(['this-device', null]));
      expect(topics.active, isTrue);
      Net.instance.id = 'another-device';
      expect(topics.active, isFalse);
      expect(hits(engine), isEmpty);
      expect(FollowedTopics.owner, digest(['another-device', null]));
      Net.instance.id = null;
      expect(FollowedTopics.owner, isNull);
      Net.instance.id = 'this-device';
      expect(topics.active, isTrue);
    });

    test('how long a look takes', () async {
      Net.instance.id = 'this-device';
      addTearDown(() => Net.instance.id = null);
      Buddies.instance = _Friends(50);
      final rooms = _spaces(20, 100);
      perf('rail5', 'noisy timing, median of 20: 20 spaces of 100 messages made into sources and named, 50 friends', await _timed(25, (_) {
        for (final r in rooms) {
          for (final m in r.messages) {
            TopicSource.inSpace(r.channel, m)!.ref.version;
          }
        }
      }), 'ms');
    });
  });
}

/// A Slack of one channel, for what a workspace says of itself: who this person is in it ([me]), and what of the channel
/// ([channel]). It hands out the very list it keeps.
class _Many extends _Busy implements InboxWorkspaces {
  _Many(DateTime now) : super(chats: 1, each: 10, now: now) {
    held['c0'] = [...held['c0']!, InboxMessage(id: 'at-u5', text: '@five look', senderId: 'u1', date: now, mine: false, mentions: const [InboxMention(start: 0, length: 5, user: 'u5')])];
  }
  String me = '';
  WorkspaceChannel? channel;

  @override
  String get id => 'slack';
  @override
  String get name => 'Slack';
  @override
  List<InboxMessage> messagesOf(String chatId) => held[chatId] ?? const [];
  @override
  bool offers(WorkspaceFeature f) => true;
  @override
  bool hidden(String workspace) => false;
  @override
  bool synced(String workspace) => workspace == 'T1';
  @override
  List<InboxWorkspace> get workspaces => [workspaceOf('c0')!];
  @override
  InboxWorkspace? workspaceOf(String chatId) => InboxWorkspace(network: 'slack', id: 'T1', name: 'Acme', me: me);
  @override
  WorkspaceChatKind kindOf(String chatId) => WorkspaceChatKind.channel;
  @override
  WorkspaceChannel? channelOf(String chatId) => channel;
  @override
  List<String> typingIn(String chatId) => const [];
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}
