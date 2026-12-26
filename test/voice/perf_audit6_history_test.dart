// A loaded machine takes its time to write a hundred whole histories; a test cut short would go on under the next one.
@Timeout(Duration(minutes: 10))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:ghost_messaging/app_state.dart';
import 'package:uplink_routes/carrier.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/voice/channels.dart' show AppHangoutStore;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/space_history.dart';
import 'package:ghost_messaging/voice/space_seals.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../support/hub_pair.dart';
import '../support/open_space_fakes.dart';

// The sixth performance audit, batch "history": what one message or reaction costs a space to keep
// (lib/voice/space_history.dart, AppHangoutStore, HangoutRoom's journals).
//
// - history1: each message that came had the space's whole file written again, every thumbnail in it encoded again on
//   the isolate that draws.
// - history2: what was still written whole was made into JSON on the isolate that draws; and each reaction, vote and
//   deletion had its whole journal encoded.
// - history3, history4: the same journals, by how much they are and how often: up to 256 in a row in one turn, and
//   twice for one's own reaction.
//
// Each measurement prints `PERF|<finding>|<what>|<number>|<unit>`. All are exact counts.
void perf(String finding, String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

/// A store that counts what is kept of each of a space's journals, by the letters after its room (`votes` for the
/// votes themselves, which have none): how many times it was written, and how many characters in all.
class _Counting extends MemoryHangoutStore {
  final calls = <String, int>{}, chars = <String, int>{};

  /// Each write, in order, among whatever else a test puts here.
  final log = <String>[];

  @override
  void keepVotes(String room, String votes) {
    final at = room.indexOf(':'), part = at < 0 ? 'votes' : room.substring(at + 1);
    calls[part] = (calls[part] ?? 0) + 1;
    chars[part] = (chars[part] ?? 0) + votes.length;
    log.add(part);
    super.keepVotes(room, votes);
  }

  int of(Iterable<String> parts) => parts.fold(0, (n, p) => n + (calls[p] ?? 0));
  int charsOf(Iterable<String> parts) => parts.fold(0, (n, p) => n + (chars[p] ?? 0));

  void reset() {
    calls.clear();
    chars.clear();
    log.clear();
  }
}

/// Someone else in the space, over the relay's stand-in, with a key of their own.
class _Person {
  _Person(this.channel, FakeHub hub) : keys = NetKeys.generate() {
    route = FakeRoute(hub, keys.id);
  }
  final VoiceChannel channel;
  final NetKeys keys;
  late final FakeRoute route;
  String get id => keys.id;
  static int _seals = 0;

  /// A seal by them as long as a real one, for what [SpaceSeals.checker] answers for here.
  String seal() {
    final n = ++_seals;
    return SpaceSeals.pack(keys.public, Uint8List(64)..buffer.asByteData().setUint32(0, n));
  }

  Future<void> join() => route.join(channel.chatRoom, channel.chatToken);
  void say(Map<String, Object?> what) => route.send(channel.chatRoom, NetCrypto.seal(channel.key, utf8.encode(jsonEncode(what))));
}

/// Until all that was said has been heard, checked and kept.
Future<void> settle() async {
  for (var i = 0; i < 40; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

final _start = DateTime.now().millisecondsSinceEpoch - const Duration(days: 4).inMilliseconds;

/// The [i]th of a space's messages: 80 characters or so, signed, a minute after the one before.
HangoutMessage _message(int i, _Person by, {String name = 'Ann Example'}) => HangoutMessage(
      id: i.toRadixString(16).padLeft(16, '0'),
      from: by.id,
      name: name,
      text: 'Message $i of a conversation that went on for quite a while, as these ones will.',
      at: _start + i * 60000,
      seal: by.seal(),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final history = SpaceHistory.instance;
  late NetKeys owner, me;
  late VoiceChannel channel;
  late FakeHub hub;

  setUp(() {
    owner = NetKeys.generate();
    me = NetKeys.generate();
    channel = VoiceChannel(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), name: 'general', kind: SpaceKind.text, owner: NetCrypto.hex(owner.public));
    hub = FakeHub();
    // Every seal holds, answered as the isolate that checks them does: in a turn of its own for each lot.
    SpaceSeals.forget();
    SpaceSeals.checker = (jobs) async {
      await Future<void>.delayed(Duration.zero);
      return List.filled(jobs.length, true);
    };
  });
  tearDown(() => SpaceSeals.checker = core.verifyAll);

  HangoutRoom roomWith(HangoutStore store) => HangoutRoom(channel: channel, route: FakeRoute(hub, me.id), name: 'Matt', signer: KeysSigner(me), store: store);

  group('the file', () {
    late Directory dir;
    late File base;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('perf-history');
      history.dirForTest = dir;
      base = File('${dir.path}/${channel.chatRoom}.json');
    });
    tearDown(() {
      history.dirForTest = null;
      dir.deleteSync(recursive: true);
    });

    /// The space with [n] messages by [by] on the disk, open, with [by] in it.
    Future<HangoutRoom> held(int n, _Person by) async {
      base.writeAsStringSync(jsonEncode([for (var i = 0; i < n; i++) _message(i, by).toStored()]));
      final room = roomWith(AppHangoutStore(AppState()));
      expect(room.messages.length, n);
      await room.open();
      await by.join();
      await settle();
      await history.flush();
      return room;
    }

    void reset() {
      SpaceHistory.wholeWrites = SpaceHistory.bytesWritten = HangoutMessage.storedMade = 0;
    }

    for (final n in [300, 1000, 5000]) {
      test('history1: 100 messages, each a moment after the last, in a space of $n', () async {
        final ann = _Person(channel, hub);
        final room = await held(n, ann);
        reset();
        for (var i = n; i < n + 100; i++) {
          ann.say({'t': 'msg', ..._message(i, ann).toJson()});
          await settle();
          expect(room.messages.last.id, _message(i, ann).id);
          await history.flush();
        }
        perf('history1', '100 messages one at a time in a space of $n: whole files written', SpaceHistory.wholeWrites, 'files');
        perf('history1', '100 messages one at a time in a space of $n: bytes given to the disk', SpaceHistory.bytesWritten, 'bytes');
        perf('history1', '100 messages one at a time in a space of $n: messages made ready to store on the isolate that draws', HangoutMessage.storedMade, 'messages');
        // Each alone, however many the space holds: about 350 bytes with its seal.
        expect(SpaceHistory.wholeWrites, 0);
        expect(SpaceHistory.bytesWritten, lessThan(100 * 512));
        expect(HangoutMessage.storedMade, 100);
        // Started again, the space is as it was left.
        final again = roomWith(AppHangoutStore(AppState()));
        expect(again.messages.map((m) => jsonEncode(m.toJson())), room.messages.map((m) => jsonEncode(m.toJson())));
        room.dispose();
        again.dispose();
      });
    }

    test('history2: what is written whole of a space of 5,000', () async {
      final ann = _Person(channel, hub);
      final all = [for (var i = 0; i < 5000; i++) _message(i, ann)];
      final text = jsonEncode([for (final m in all) m.toStored()]);

      // Its first save.
      final store = AppHangoutStore(AppState());
      reset();
      store.keepMessages(channel.chatRoom, all);
      await history.flush();
      perf('history2', 'a space of 5000 saved whole: messages made ready to store on the isolate that draws', HangoutMessage.storedMade, 'messages');
      expect(HangoutMessage.storedMade, 0, reason: 'made aside');
      expect(base.readAsStringSync() == text, isTrue, reason: 'byte for byte what it always was');

      // A deletion.
      final room = roomWith(AppHangoutStore(AppState()));
      await room.open();
      await ann.join();
      await settle();
      await history.flush();
      reset();
      ann.say({'t': 'del', 'id': all[2500].id, 'sl': ann.seal()});
      await settle();
      expect(room.messages.length, 4999);
      await history.flush();
      perf('history2', 'one deletion in a space of 5000: messages made ready to store on the isolate that draws', HangoutMessage.storedMade, 'messages');
      expect(HangoutMessage.storedMade, 0, reason: 'made aside');
      expect(base.readAsStringSync() == jsonEncode([for (final m in room.messages) m.toStored()]), isTrue);
      room.dispose();

      // A small one is made where it is.
      base.deleteSync();
      reset();
      store.keepMessages(channel.chatRoom, all.sublist(0, 300));
      await history.flush();
      perf('history2', 'a space of 300 saved whole: messages made ready to store on the isolate that draws', HangoutMessage.storedMade, 'messages');
      expect(HangoutMessage.storedMade, 300);
    });

    test('history4: the relay is told how far this device has read only once what it read is kept', () async {
      final relay = MemoryHub();
      HubCarrier dial(NetKeys keys, {void Function(String, String)? keep}) => HubCarrier(url: relay.url, signer: KeysSigner(keys), dial: relay.dial, kept: const {}, keep: keep);
      Future<void> until(bool Function() yes) async {
        for (var i = 0; i < 500 && !yes(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(yes(), isTrue);
      }

      // Someone says 40 things and reacts to each, and goes.
      late final void Function(String, String) keep;
      final theirs = dial(owner), mine = dial(me, keep: (name, at) => keep(name, at));
      addTearDown(theirs.stop);
      addTearDown(mine.stop);
      await theirs.start();
      final there = HangoutRoom(channel: channel, route: HubVoiceRoute(theirs), name: 'Ann', signer: KeysSigner(owner), store: MemoryHangoutStore());
      await until(() => theirs.state.value == CarrierState.up);
      await there.open();
      for (var i = 0; i < 40; i++) {
        expect(there.send('Message $i'), isTrue);
        expect(there.react(there.messages.last, '❤️'), isTrue);
      }
      await settle();
      await theirs.alive();
      there.dispose();

      // This device comes, and is handed them.
      final store = _Kept(_Counting());
      final room = HangoutRoom(channel: channel, route: HubVoiceRoute(mine), name: 'Matt', signer: KeysSigner(me), store: store);
      var told = 0;
      String? file, reactions;
      var tail = false;
      keep = (name, at) {
        if (!name.endsWith(channel.chatRoom) || at == '0') return;
        told++;
        store.journals.log.add('told');
        file = base.existsSync() ? base.readAsStringSync() : null;
        tail = File('${dir.path}/${channel.chatRoom}.tail').existsSync();
        reactions = store.votesOf('${channel.chatRoom}:r');
      };
      await mine.start();
      await until(() => mine.state.value == CarrierState.up);
      await room.open();
      await until(() => told > 0);
      expect(room.messages.length, 40);
      expect((jsonDecode(file!) as List).map((m) => (m as Map)['id']), room.messages.map((m) => m.id), reason: 'every message in the file that a build from before reads');
      expect(tail, isFalse);
      expect((jsonDecode(reactions!) as Map).keys.toSet(), room.messages.map((m) => m.id).toSet());

      // A reaction still to be written as the relay is about to be told is written first.
      expect(room.react(room.messages.first, '👍'), isTrue);
      unawaited(mine.localReplay[channel.chatRoom]!());
      expect(store.votesOf('${channel.chatRoom}:r'), contains('👍'));
      room.dispose();
      await history.flush();
    });

    test('history4: nor is it told while the seals of what it handed over are being checked', () async {
      final relay = MemoryHub(), store = _Kept(_Counting());
      HubCarrier dial(NetKeys keys, {void Function(String, String)? keep}) => HubCarrier(url: relay.url, signer: KeysSigner(keys), dial: relay.dial, kept: const {}, keep: keep);
      Future<void> until(bool Function() yes) async {
        for (var i = 0; i < 500 && !yes(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(yes(), isTrue);
      }

      /// This device, come to the space: what of it is kept as the relay is first told how far it has read.
      Future<(HangoutRoom, HubCarrier, Future<(List<Object?>, String?)>)> come() async {
        final told = Completer<(List<Object?>, String?)>();
        final mine = dial(me, keep: (name, at) {
          if (name.endsWith(channel.chatRoom) && at != '0' && !told.isCompleted) told.complete((jsonDecode(base.readAsStringSync()) as List, store.votesOf('${channel.chatRoom}:r')));
        });
        addTearDown(mine.stop);
        await mine.start();
        await until(() => mine.state.value == CarrierState.up);
        final room = HangoutRoom(channel: channel, route: HubVoiceRoute(mine), name: 'Matt', signer: KeysSigner(me), store: store);
        await room.open();
        return (room, mine, told.future);
      }

      final theirs = dial(owner);
      addTearDown(theirs.stop);
      await theirs.start();
      await until(() => theirs.state.value == CarrierState.up);
      final there = HangoutRoom(channel: channel, route: HubVoiceRoute(theirs), name: 'Ann', signer: KeysSigner(owner), store: MemoryHangoutStore());
      await there.open();
      expect(there.send('One') && there.send('Two'), isTrue);
      final (first, gone, before) = await come();
      expect((await before).$1.length, 2);
      first.dispose();
      await gone.stop();

      // While it is away one is changed, with a reaction to it, and the other taken back.
      there.edit(there.messages.first, 'One, changed');
      expect(there.react(there.messages.first, '❤️'), isTrue);
      there.delete(there.messages.last);
      await settle();
      await theirs.alive();
      final checked = Completer<void>();
      SpaceSeals.forget();
      SpaceSeals.checker = (jobs) async {
        await checked.future;
        return List.filled(jobs.length, true);
      };
      final (room, _, told) = await come();
      await Future.any([told, Future<void>.delayed(const Duration(milliseconds: 300))]);
      checked.complete();
      final (file, reactions) = await told;
      expect(file.map((m) => (m as Map)['x']), ['One, changed'], reason: 'stopped here, it is handed neither again');
      expect(reactions, contains('❤️'));
      room.dispose();
      there.dispose();
      await history.flush();
    });
  });

  group('the journals', () {
    const reactionParts = ['r', 'rs'];

    /// The space with [messages] in it by [people], all of them in it, and what is kept counted from here.
    Future<(HangoutRoom, _Counting, List<_Person>)> open({required int messages, int people = 16}) async {
      final others = [for (var i = 0; i < people; i++) _Person(channel, hub)];
      final store = _Counting()..keepMessages(channel.chatRoom, [for (var i = 0; i < messages; i++) _message(i, others[i % people], name: 'Person ${i % people}')]);
      final room = roomWith(store);
      await room.open();
      for (final p in others) {
        await p.join();
      }
      await settle();
      store.reset();
      return (room, store, others);
    }

    /// [n] signed reactions, one a person and a message, all heard in one turn as a relay hands them over.
    Future<void> react(HangoutRoom room, List<_Person> people, int n) async {
      for (var i = 0; i < n; i++) {
        final by = people[i % people.length], on = room.messages[i ~/ people.length];
        by.say({'t': 'react', 'id': on.id, 'e': '❤️', 'on': true, 'at': on.at + 1000 + i, 'sl': by.seal()});
      }
      await settle();
    }

    /// How many reactions there are on all of [room].
    int reactionsIn(HangoutRoom room) => room.messages.fold(0, (n, m) => n + room.reactionsOn(m).fold<int>(0, (n, t) => n + t.count));

    for (final (finding, n) in [('history2', 256), ('history3', 256), ('history3', 1200), ('history4', 300)]) {
      test('$finding: $n signed reactions handed over at once', () async {
        final (room, store, people) = await open(messages: 100);
        await react(room, people, n);
        expect(reactionsIn(room), n);
        perf(finding, '$n signed reactions handed over at once: times the reactions and their seals are written', store.of(reactionParts), 'writes');
        perf(finding, '$n signed reactions handed over at once: characters of JSON made', store.charsOf(reactionParts), 'characters');
        // Once for each lot of seals checked, the two together: at most a whole copy of them each time.
        final lots = (n / SpaceSeals.batch).ceil();
        expect(store.of(reactionParts), 2 * lots);
        expect(store.charsOf(reactionParts), lessThanOrEqualTo(lots * reactionParts.fold(0, (n, p) => n + store.votesOf('${channel.chatRoom}:$p')!.length)));
        // What is kept in the end is all of them, with their seals: another room over the same store has the same.
        expect(store.votesOf('${channel.chatRoom}:r'), jsonEncode(room.reactions.toJson()));
        expect(store.votesOf('${channel.chatRoom}:rs'), jsonEncode(room.reactions.sealsJson()));
        final again = roomWith(store);
        expect(again.reactions.toJson(), room.reactions.toJson());
        expect(again.reactions.sealsJson(), room.reactions.sealsJson());
        room.dispose();
        again.dispose();
      });
    }

    test('history2, history3: signed deletions handed over at once', () async {
      for (final (finding, n) in [('history2', 200), ('history3', 100)]) {
        final (room, store, people) = await open(messages: 260);
        final gone = room.messages.sublist(0, n);
        final by = {for (final p in people) p.id: p};
        people.first.say({'t': 'dels', 'd': [for (final m in gone) {'id': m.id, 'by': m.from, 'sl': by[m.from]!.seal()}]});
        await settle();
        expect(room.messages.length, 260 - n);
        perf(finding, '$n signed deletions handed over at once: times the deletions are written', store.of(['d']), 'writes');
        perf(finding, '$n signed deletions handed over at once: characters of JSON made', store.charsOf(['d']), 'characters');
        expect(store.of(['d']), 1);
        expect([for (final t in jsonDecode(store.votesOf('${channel.chatRoom}:d')!) as List) (t as Map)['id']], [for (final m in gone) m.id]);
        room.dispose();
      }
    });

    test('history3: 256 signed votes handed over at once', () async {
      // Thirty-two polls of eight people's votes each.
      final (room, store, people) = await open(messages: 32, people: 8);
      room.messages = [for (final m in room.messages) HangoutMessage(id: m.id, from: m.from, name: m.name, text: m.text, at: m.at, seal: m.seal, poll: const PollSpec(options: ['Sushi', 'Pasta']))];
      for (var i = 0; i < 256; i++) {
        final by = people[i % 8], poll = room.messages[i ~/ 8];
        by.say({'t': 'vote', 'p': poll.id, 'c': [i % 2], 'at': poll.at + 1000 + i, 'sl': by.seal()});
      }
      await settle();
      expect(room.messages.fold<int>(0, (n, m) => n + room.tally(m).counts.fold(0, (a, b) => a + b)), 256);
      perf('history3', '256 signed votes handed over at once: times the votes and their seals are written', store.of(['votes', 'vs']), 'writes');
      perf('history3', '256 signed votes handed over at once: characters of JSON made', store.charsOf(['votes', 'vs']), 'characters');
      expect(store.of(['votes', 'vs']), 2);
      final again = roomWith(store)..messages = room.messages;
      expect([for (final m in room.messages) again.tally(m).counts], [for (final m in room.messages) room.tally(m).counts]);
      room.dispose();
      again.dispose();
    });

    test('history4: one reaction of this device\'s own', () async {
      final (room, store, _) = await open(messages: 20);
      expect(room.react(room.messages.first, '❤️'), isTrue);
      await room.sealed;
      await settle();
      perf('history4', 'one reaction of this device\'s own: times the reactions are written', store.of(['r']), 'writes');
      perf('history4', 'one reaction of this device\'s own: times their seals are written', store.of(['rs']), 'writes');
      expect(store.calls, {'r': 1, 'rs': 1});
      expect(SpaceSeals.signer(((jsonDecode(store.votesOf('${channel.chatRoom}:rs')!) as Map)[room.messages.first.id] as Map)[me.id]['❤️']), me.id, reason: 'kept with its seal');
      room.dispose();
    });

    test('history3: reactions, votes and deletions that come together are each written once', () async {
      final (room, store, people) = await open(messages: 24, people: 2);
      final ann = people.first, all = room.messages;
      room.messages = [HangoutMessage(id: all.first.id, from: all.first.from, name: 'Ann', text: 'Lunch?', at: all.first.at, poll: const PollSpec(options: ['Sushi', 'Pasta'])), ...all.skip(1)];
      for (var i = 0; i < 5; i++) {
        ann.say({'t': 'react', 'id': all[i].id, 'e': '👍', 'on': true, 'at': all[i].at + 1, 'sl': ann.seal()});
        ann.say({'t': 'vote', 'p': all.first.id, 'c': [i % 2], 'at': all.first.at + 1 + i, 'sl': ann.seal()});
        ann.say({'t': 'del', 'id': all[10 + 2 * i].id, 'sl': ann.seal()});
      }
      await settle();
      expect(store.calls, {for (final part in ['r', 'rs', 'votes', 'vs', 'd']) part: 1});
      final again = roomWith(store)..messages = room.messages;
      expect(again.messages.length, 19);
      expect(reactionsIn(again), 5);
      expect(again.reactions.sealsJson(), room.reactions.sealsJson());
      expect(again.tally(again.messages.first).counts, [1, 0]);
      expect([for (final t in jsonDecode(store.votesOf('${channel.chatRoom}:d')!) as List) (t as Map)['id']], [for (var i = 0; i < 5; i++) all[10 + 2 * i].id]);
      room.dispose();
      again.dispose();
    });

    test('history3: what is done as the space is closed is kept before it is', () async {
      for (final (closing, leave) in <(String, void Function(HangoutRoom))>[('disposed', (r) => r.dispose()), ('closed', (r) => unawaited(r.close())), ('closed where it was never open', (r) => unawaited(r.close()))]) {
        final store = _Counting();
        HangoutRoom there() => HangoutRoom(channel: channel, route: FakeRoute(hub, me.id), name: 'Matt', store: store);
        final room = there();
        if (!closing.contains('never')) await room.open();
        room.messages = [for (var i = 0; i < 3; i++) HangoutMessage(id: 'id$i', from: i == 2 ? me.id : owner.id, name: 'Ann', text: 'Message $i', at: _start + i, poll: i == 1 ? const PollSpec(options: ['Sushi', 'Pasta']) : null)];
        expect(room.react(room.messages[0], '❤️'), isTrue);
        expect(room.vote(room.messages[1], [1]), isTrue);
        room.delete(room.messages[2]);
        leave(room);
        // Before anything else can happen, and another over the same store reads it.
        final again = there()..messages = room.messages;
        expect([for (final r in again.reactionsOn(again.messages[0])) (r.emoji, r.mine)], [('❤️', true)], reason: closing);
        expect(again.tally(again.messages[1]).counts, [0, 1], reason: closing);
        expect(jsonDecode(store.votesOf('${channel.chatRoom}:d')!), [{'id': 'id2', 'by': me.id, 'of': me.id}], reason: closing);
        await settle();
      }
    });

    test('history4: what is said while the relay is out of reach is kept at each word, as ever', () async {
      final store = _Counting();
      final room = roomWith(store);
      for (var i = 0; i < 10; i++) {
        expect(room.send('Word $i'), isTrue);
        // Before anything else can happen.
        expect(store.votesOf('${channel.chatRoom}:o'), contains('Word $i'));
      }
      await room.sealed;
      await settle();
      perf('history4', 'ten words said out of reach: times what is still to be sent is written', store.of(['u', 'o', 's']), 'writes');
      expect(store.of(['u', 'o', 's']), 10);
      room.dispose();
    });
  });
}

/// The app's store for the messages (files) with [journals] for the rest.
class _Kept extends AppHangoutStore {
  _Kept(this.journals) : super(AppState());
  final _Counting journals;
  @override
  String? votesOf(String room) => journals.votesOf(room);
  @override
  void keepVotes(String room, String votes) => journals.keepVotes(room, votes);
}
