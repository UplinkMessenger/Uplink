import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_crypto/crypto.dart' show NetKeys, NetCrypto;
import 'package:ghost_messaging/net/hub_carrier.dart' show RoomEvent, KeysSigner;
import 'package:ghost_messaging/ui/common/common.dart' show GhostPage;
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/ui/chat/poll_card.dart';
import 'package:ghost_messaging/ui/people/standing.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../support/space_call_harness.dart';

/// Polls on the screen: a poll drawn as its card, voted on by a
/// press, and asked from the + .
const _maya = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _kevin = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

class _Route implements VoiceRoute {
  _Route(this.me, this.key);
  @override
  final String me;
  final List<int> key;

  /// What was said in the room, opened.
  final said = <Map<String, dynamic>>[];
  @override
  Future<List<String>> join(String room, String token) async => const [];
  @override
  void leave(String room) {}
  @override
  void send(String room, Uint8List bytes) {
    final clear = NetCrypto.open(key, bytes);
    if (clear != null) said.add((jsonDecode(utf8.decode(clear)) as Map).cast<String, dynamic>());
  }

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

({HangoutRoom room, _Route route}) _room({bool circle = true, List<HangoutMessage> Function(String me)? messages}) {
  final keys = NetKeys.generate(), owner = NetKeys.generate();
  final channel = VoiceChannel(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), name: 'general', owner: NetCrypto.hex(owner.public), kind: SpaceKind.text, circle: circle ? 'c' * 64 : null);
  final store = MemoryHangoutStore();
  store.keepRoster(channel.chatRoom, Roster.first(channel.owner));
  final at = DateTime(2026, 11, 19, 9).millisecondsSinceEpoch;
  store.keepMessages(channel.chatRoom, messages?.call(keys.id) ??
      [
        HangoutMessage(id: '1', from: _maya, name: 'Maya Chen', text: 'Morning all!', at: at),
        HangoutMessage(id: '2', from: _kevin, name: 'Kevin Moss', text: 'Coffee first.', at: at + 60000),
      ]);
  final route = _Route(keys.id, channel.key);
  return (room: HangoutRoom(channel: channel, route: route, name: 'Me', signer: KeysSigner(keys), store: store), route: route);
}

void main() {
  testWidgets('a poll is a card of its answers; a press votes, another press on it takes the vote back', (tester) async {
    final h = await SpaceHarness.load(tester);
    final (:room, :route) = _room();
    await room.open();
    expect(room.sendPoll('Movie tonight?', PollSpec.of(['Yes', 'No'])!), isTrue);
    final poll = room.messages.last;
    await h.shoot(tester, GhostPage(title: '# general', body: HangoutChat(room: room)), 'space-poll');
    expect(find.byKey(ValueKey('poll-${poll.id}')), findsOneWidget);
    expect(find.text('Movie tonight?'), findsOneWidget);
    expect(find.text('No votes yet'), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('poll-${poll.id}-option-0')));
    await tester.pump();
    expect(route.said.lastWhere((m) => m['t'] == 'vote')['c'], [0]);
    expect(find.text('1 vote'), findsOneWidget);
    await h.again(tester, 'space-poll-voted');
    await tester.tap(find.byKey(ValueKey('poll-${poll.id}-option-0')));
    await tester.pump();
    expect(route.said.lastWhere((m) => m['t'] == 'vote')['c'], isEmpty, reason: 'taken back');
    expect(find.text('No votes yet'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a poll is asked from its page: a question and two answers, more added, and Ask sends it', (tester) async {
    final h = await SpaceHarness.load(tester);
    final (:room, :route) = _room();
    await room.open();
    await h.shoot(tester, NewPollScreen(room: room), 'new-poll');
    Future<void> write(Key key, String words) async {
      await tester.enterText(find.descendant(of: find.byKey(key), matching: find.byType(EditableText)), words);
      await tester.pump();
    }

    await write(const ValueKey('poll-question'), 'Where to?');
    await write(const ValueKey('poll-answer-0'), 'Beach');
    await tester.tap(find.byKey(const ValueKey('poll-add-answer')));
    await tester.pump();
    await write(const ValueKey('poll-answer-1'), 'Mountains');
    await write(const ValueKey('poll-answer-2'), 'Lake');
    await tester.tap(find.byKey(const ValueKey('poll-ask')));
    await tester.pump();
    final sent = route.said.lastWhere((m) => m['t'] == 'msg');
    expect(sent['w'], 'Where to?');
    expect(sent['pl'], {'o': ['Beach', 'Mountains', 'Lake']});
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a poll keeps its answers if posting rights disappear before Ask and retries after access returns', (tester) async {
    final h = await SpaceHarness.load(tester);
    final (:room, :route) = _room();
    await room.open();
    addTearDown(room.close);
    await h.shoot(tester, NewPollScreen(room: room), 'poll-lost-permission');
    Finder field(String key) => find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(EditableText));
    await tester.enterText(field('poll-question'), 'When?');
    await tester.enterText(field('poll-answer-0'), 'Today');
    await tester.enterText(field('poll-answer-1'), 'Tomorrow');
    await tester.pump();
    room.mayPost = (_) => false;
    final ask = find.byKey(const ValueKey('poll-ask'));
    await tester.tap(ask);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text("Couldn't ask the poll here."), findsOneWidget);
    expect(tester.widget<EditableText>(field('poll-answer-1')).controller.text, 'Tomorrow');
    expect(route.said.where((m) => m['pl'] != null), isEmpty);
    room.mayPost = (_) => true;
    await tester.tap(ask);
    await tester.pump();
    final sent = route.said.where((m) => m['pl'] != null).single;
    expect(sent['w'], 'When?');
    expect(sent['pl'], {'o': ['Today', 'Tomorrow']});
    await tester.pump(const Duration(seconds: 7));
  });

  test('who chose what goes beside the poll and not in it, and an older app’s poll names nobody', () {
    final spec = PollSpec.of(['Yes', 'No'], shown: true)!;
    final said = HangoutMessage(id: 'p', from: _maya, name: 'Maya', text: 'Tonight?', at: 1, poll: spec).toJson();
    expect(said['pw'], 1);
    expect(said['pl'], PollSpec.of(['Yes', 'No'])!.toJson(), reason: 'what is signed is what an older app keeps');
    expect(HangoutMessage.fromJson(said, _maya)!.poll!.shown, isTrue);
    expect(HangoutMessage.fromJson({...said}..remove('pw'), _maya)!.poll!.shown, isFalse);
  });

  test('the people of a poll stand in the order they came, once each, under the device they last voted with', () {
    final tally = tallyPoll(PollSpec.of(['a', 'b'])!, {
      'phone': const PollVote([0], 10),
      'desk': const PollVote([1], 30),
      'sam': const PollVote([1], 20),
      'leo': const PollVote([], 40),
      'mine2': const PollVote([0], 5),
    }, personOf: (id) => switch (id) { 'phone' || 'desk' => 'maya', 'mine' || 'mine2' => 'me', _ => id }, me: 'mine');
    expect(tally.people, [['mine'], ['sam', 'desk']]);
    expect(tally.counts, [1, 2]);
    expect(tally.voters, 3);
    expect(tally.mine, [0]);
  });

  testWidgets('its bars are the people in it, and you cross from one answer to another', (tester) async {
    final h = await SpaceHarness.load(tester);
    final (:room, route: _) = _room();
    await room.open();
    expect(room.sendPoll('Tonight?', PollSpec.of(['Yes', 'No'], shown: true)!), isTrue);
    await h.shoot(tester, GhostPage(title: '# general', body: HangoutChat(room: room)), 'space-poll-people');
    final poll = room.messages.last;
    Finder option(int i) => find.byKey(ValueKey('poll-${poll.id}-option-$i'));
    Finder faces(int i) => find.descendant(of: option(i), matching: find.byType(StandingFace));
    expect(find.text('Everyone here sees who chose what.'), findsOneWidget);
    expect(find.byType(StandingFace), findsNothing);
    final before = [for (var i = 0; i < 2; i++) tester.getRect(option(i))];
    await tester.tap(option(0));
    await tester.pumpAndSettle();
    expect(faces(0), findsOneWidget);
    expect(find.text('Everyone here sees who chose what.'), findsOneWidget);
    expect([for (var i = 0; i < 2; i++) tester.getRect(option(i))], before, reason: 'a vote moves no answer');
    final from = tester.getTopLeft(faces(0));
    await tester.tap(option(1));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    // On the way: the one that crosses, and the place kept for it.
    expect(find.descendant(of: find.byType(Flow), matching: find.byType(StandingFace)), findsOneWidget);
    expect(faces(1), findsOneWidget);
    await tester.pumpAndSettle();
    expect(faces(0), findsNothing);
    expect(faces(1), findsOneWidget);
    expect(tester.getTopLeft(faces(1)).dy, greaterThan(from.dy));
    expect(tester.hasRunningAnimations, isFalse);
  });
}
