// Poll votes in a space (lib/voice/space_votes.dart): the newest vote wins whatever order votes arrive in, and each
// one's signature can come later. Only a change to the count redraws the chat.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/space_seals.dart';
import 'package:ghost_messaging/voice/voice.dart';

class _VoteStore extends MemoryHangoutStore {
  final stored = Completer<void>();
  bool Function(String key, String value)? watching;

  @override
  void keepVotes(String room, String votes) {
    super.keepVotes(room, votes);
    if (!stored.isCompleted && watching?.call(room, votes) == true) stored.complete();
  }
}

class _VoteRoute implements VoiceRoute {
  _VoteRoute(this.me);
  @override
  final String me;
  final _packets = StreamController<({String room, String from, Uint8List bytes})>.broadcast();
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
  Stream<({String room, String from, Uint8List bytes})> get packets => _packets.stream;
  @override
  Stream<({String room, List<String> members})> get looks => const Stream.empty();
  void deliver(String room, String from, List<int> key, Map<String, Object?> payload) {
    _packets.add((room: room, from: from, bytes: NetCrypto.seal(key, utf8.encode(jsonEncode(payload)))));
  }
}

void main() {
  group('SpaceVotes', () {
    test('same-tick withdrawal stays newer than the original vote on both devices', () {
      final local = SpaceVotes(), other = SpaceVotes();
      PollVote cast(List<int> choices) {
        final vote = PollVote(choices, local.nextLocalTime('poll', 'sam', 100));
        expect(local.take('poll', 'sam', vote).changed, isTrue);
        return vote;
      }

      final yes = cast([0]), withdrawal = cast([]);
      expect([yes.at, withdrawal.at], [100, 101]);
      expect(other.take('poll', 'sam', withdrawal).changed, isTrue);
      expect(other.take('poll', 'sam', yes).changed, isFalse);
      for (final votes in [local, other]) {
        expect(votes.votesFor('poll').single.value.choices, isEmpty);
        expect(votes.nextLocalTime('poll', 'sam', 100), 102);
        expect(votes.nextLocalTime('poll', 'sam', 200), 200);
        expect(votes.nextLocalTime('poll', 'leo', 100), 100);
        expect(votes.nextLocalTime('other', 'sam', 100), 100);
      }
    });

    test('enforces last-write-wins ordering on out-of-order and duplicate votes', () {
      final votes = SpaceVotes();
      const spec = PollSpec(options: ['A', 'B', 'C']);

      // First vote is accepted and marks both changed and dirty.
      expect(votes.take('p1', 'alice', const PollVote([0], 100)), (changed: true, dirty: true));
      expect(votes.tally('p1', spec, personOf: (id) => id, me: 'alice').counts, [1, 0, 0]);

      // Exact duplicate (unsigned) is a no-op: neither changed nor dirty.
      expect(votes.take('p1', 'alice', const PollVote([0], 100)), (changed: false, dirty: false));

      // Out-of-order older vote is ignored.
      expect(votes.take('p1', 'alice', const PollVote([1], 90)), (changed: false, dirty: false));
      expect(votes.tally('p1', spec, personOf: (id) => id, me: 'alice').counts, [1, 0, 0]);

      // Newer vote replaces the older one and clears any stale seal if unsigned.
      expect(votes.take('p1', 'alice', const PollVote([2], 120), seal: 'seal-120'), (changed: true, dirty: true));
      expect(votes.holds('p1', 'alice', 120, sealed: true), isTrue);
      expect(votes.take('p1', 'alice', const PollVote([1], 130)), (changed: true, dirty: true));
      expect(votes.holds('p1', 'alice', 130, sealed: false), isTrue);
      expect(votes.holds('p1', 'alice', 130, sealed: true), isFalse);
      expect(votes.tally('p1', spec, personOf: (id) => id, me: 'alice').counts, [0, 1, 0]);
    });

    test('upgrades an unsigned held vote with a seal without triggering a UI change', () {
      final votes = SpaceVotes();
      expect(votes.take('p1', 'bob', const PollVote([1], 500)), (changed: true, dirty: true));
      expect(votes.holds('p1', 'bob', 500, sealed: true), isFalse);

      // Same timestamp with different choices is ignored and does not attach the seal.
      expect(votes.take('p1', 'bob', const PollVote([0], 500), seal: 'wrong'), (changed: false, dirty: false));
      expect(votes.holds('p1', 'bob', 500, sealed: true), isFalse);

      // Same timestamp and identical choices upgrades seal: dirty=true (persist), changed=false (no UI churn).
      expect(votes.take('p1', 'bob', const PollVote([1], 500), seal: 'seal-bob'), (changed: false, dirty: true));
      expect(votes.holds('p1', 'bob', 500, sealed: true), isTrue);

      // Replaying the same sealed vote again is completely idempotent.
      expect(votes.take('p1', 'bob', const PollVote([1], 500), seal: 'seal-bob'), (changed: false, dirty: false));
    });

    test('sealOn attaches own seal only when timestamp still matches', () {
      final votes = SpaceVotes();
      votes.take('p1', 'me', const PollVote([0], 100));
      expect(votes.sealOn('p1', 'me', 99, 'stale'), isFalse);
      expect(votes.sealOn('p1', 'me', 100, 'seal-100'), isTrue);
      expect(votes.sealOn('p1', 'me', 100, 'seal-100'), isFalse);
      final wire = votes.toJsonFor(['p1'], (_, _) => true);
      expect(votes.sealsJson(wire), {'p1': {'me': 'seal-100'}});
    });

    test('storage round-trip preserves votes, seals, and prioritizes active polls over evicted ones', () {
      final votes = SpaceVotes();
      // Insert active polls first (older in insertion order), then >200 inactive polls after them.
      votes.take('active-1', 'alice', const PollVote([0], 10), seal: 's-a1');
      votes.take('active-2', 'bob', const PollVote([1], 20), seal: 's-a2');
      for (var i = 0; i < SpaceVotes.pollsKept + 10; i++) {
        votes.take('old-$i', 'carol', PollVote([0], 100 + i));
      }

      final encoded = votes.encodeForStorage(activePolls: {'active-1', 'active-2'});
      final restored = SpaceVotes()
        ..loadFromStorage(votesJson: encoded.votesJson, sealsJson: encoded.sealsJson);

      const spec = PollSpec(options: ['Yes', 'No']);
      // Active polls MUST survive eviction even though >pollsKept inactive polls were added later.
      expect(restored.tally('active-1', spec, personOf: (id) => id, me: 'alice').counts, [1, 0]);
      expect(restored.tally('active-2', spec, personOf: (id) => id, me: 'bob').counts, [0, 1]);
      expect(restored.holds('active-1', 'alice', 10, sealed: true), isTrue);
      expect(restored.holds('active-2', 'bob', 20, sealed: true), isTrue);
      // Oldest inactive polls were evicted while newest inactive polls fill the remaining cap.
      expect(restored.tally('old-0', spec, personOf: (id) => id, me: 'carol').voters, 0);
      expect(restored.tally('old-${SpaceVotes.pollsKept + 9}', spec, personOf: (id) => id, me: 'carol').voters, 1);
    });

    test('said iterates wire votes and seals safely while ignoring malformed entries', () {
      final parsed = SpaceVotes.said(
        {
          'p1': {
            'alice': [
              [0],
              100,
            ],
            'bad': 'not-a-vote',
          },
          'bad-poll': 42,
        },
        {
          'p1': {'alice': 'seal-a'},
        },
      ).toList();
      expect(parsed, hasLength(1));
      expect(parsed.single.poll, 'p1');
      expect(parsed.single.voter, 'alice');
      expect(parsed.single.vote.choices, [0]);
      expect(parsed.single.vote.at, 100);
      expect(parsed.single.seal, 'seal-a');
    });

    test('HangoutRoom preserves selective notifications on votes, duplicates, out-of-order, and seal upgrades', () async {
      final owner = NetKeys.generate();
      final voter = NetKeys.generate();
      final channel = VoiceChannel(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), name: 'polls', owner: NetCrypto.hex(owner.public));
      final route = _VoteRoute(owner.id);
      final store = _VoteStore();
      final room = HangoutRoom(channel: channel, route: route, name: 'Owner', signer: KeysSigner(owner), store: store);
      addTearDown(() async {
        await room.close();
        room.dispose();
      });
      await room.open();
      expect(room.sendPoll('Lunch?', const PollSpec(options: ['Sushi', 'Pasta'])), isTrue);
      final poll = room.messages.single;

      var roomTicks = 0;
      var shapeTicks = 0;
      room.addListener(() => roomTicks++);
      room.shape.addListener(() => shapeTicks++);

      // Own vote notifies room (_said), never shape.
      expect(room.vote(poll, const [0]), isTrue);
      expect(roomTicks, 1);
      expect(shapeTicks, 0);

      // Remote unsigned vote notifies room once, never shape.
      final at = poll.at + 100;
      route.deliver(channel.chatRoom, voter.id, channel.key, {'t': 'vote', 'p': poll.id, 'c': [1], 'at': at});
      await Future<void>.delayed(Duration.zero);
      expect(room.tally(poll).counts, [1, 1]);
      expect(roomTicks, 2);
      expect(shapeTicks, 0);

      // Duplicate and out-of-order older votes do not notify room or shape.
      route.deliver(channel.chatRoom, voter.id, channel.key, {'t': 'vote', 'p': poll.id, 'c': [1], 'at': at});
      route.deliver(channel.chatRoom, voter.id, channel.key, {'t': 'vote', 'p': poll.id, 'c': [0], 'at': at - 10});
      await Future<void>.delayed(Duration.zero);
      expect(roomTicks, 2);
      expect(shapeTicks, 0);

      // Same vote arriving signed upgrades the persisted seal without firing a UI notification.
      final seal = SpaceSeals.pack(voter.public, NetCrypto.sign(voter, SpaceSeals.voteBytes(channel.chatRoom, voter.id, poll.id, at, const [1])));
      final key = '${channel.chatRoom}:vs';
      store.watching = (room, votes) => room == key && votes.contains(voter.id);
      route.deliver(channel.chatRoom, voter.id, channel.key, {'t': 'vote', 'p': poll.id, 'c': [1], 'at': at, 'sl': seal});
      await store.stored.future;
      expect(roomTicks, 2);
      expect(shapeTicks, 0);
      final saved = jsonDecode(store.votesOf(key)!) as Map;
      expect((saved[poll.id] as Map)[voter.id], seal);
    });
  });
}
