import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:uplink_core/uplink_core.dart' show FriendRecords, Stands, Turns;
import 'package:ghost_messaging/desktop/link/link.dart' show PhoneLink;
import 'package:ghost_messaging/desktop/remote.dart';
import 'package:ghost_messaging/desktop/store.dart';
import 'package:uplink_routes/carrier.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:uplink_crypto/packet.dart';
import 'package:uplink_crypto/stores.dart';
import 'package:ghost_messaging/net/switchboard.dart';
import 'package:ghost_messaging/sms.dart';

import 'desk_link_test.dart' show MemoryStore;
import '../friends/forward_secrecy_test.dart' show Account, Book, Bus, BusCarrier, Clock;
import '../support/direct_world.dart' show PlainCarrier;
import '../support/packets.dart';

// The sixth performance audit, second pass, batch "seen": what it costs to remember that an envelope came, in the two
// lists a replay is known by (native/core/src/packets/prekeys.rs and seen.rs), which the app keeps with its choices
// (lib/net/net.dart).
//
// - seen1: two seconds after an envelope came, both lists were written again whole (5,000 one-off keys, and every
//   envelope of the day) for the one line added to each; and what a friend's device offered was written at once, the
//   whole of it for each device heard.
// - seen2: what says nothing that lasts (a computer ready for tasks every half minute, "typing" every three seconds)
//   had the same two lists written as soon as a message has.
//
// Each measurement prints `PERF|<finding>|<what>|<number>|<unit>`. Every one is an exact count.

void _perf(String finding, String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

/// Where the app keeps both lists: its choices, in memory here, adding up what is given to it to keep.
class _Kept extends MemoryFsStore {
  final Map<String, int> times = {}, size = {};

  /// Every write in the order it came, those of one save together ([next]).
  final List<List<(String, String)>> saves = [[]];

  /// How many more writes reach it, where set: the app is gone after them, in the middle of a save.
  int? takes;

  @override
  Future<void> write(String name, String value) {
    if (takes case final left?) {
      if (left == 0) return Future.value();
      takes = left - 1;
    }
    times[name] = (times[name] ?? 0) + 1;
    size[name] = (size[name] ?? 0) + value.length;
    saves.last.add((name, value));
    return super.write(name, value);
  }

  void next() => saves.add([]);

  /// Counts from here.
  void again() {
    times.clear();
    size.clear();
    saves
      ..clear()
      ..add([]);
  }

  int get written => times.values.fold(0, (a, b) => a + b);
  int get bytes => size.values.fold(0, (a, b) => a + b);

  /// Everything as it stands now, for the process after a crash: what the one before still writes never reaches it.
  _Kept left() => _Kept()..kept.addAll(kept);
}

/// What the lists are kept under: the one-off keys and the newest of them, the envelopes by day and the newest of those,
/// and what others' devices offered.
const _keys = 'fs_seen', _newKeys = 'seen_env_tail_fs', _days = 'seen_env', _newNames = 'seen_env_tail', _offers = 'fs_peers';
bool _ofKeys(String name) => name == _keys || name == _newKeys;
bool _ofNames(String name) => name.startsWith(_days) && name != _newKeys;

/// The core routes text and typing to Friends. Without its phone records
/// they wait for startup and are deliberately absent from both replay lists.
/// Record the actual deliveries. Keep only the switchboard's two lists
/// across crashes, so no separate friend history can suppress a replay.
class _SeenHost extends AppCore {
  _SeenHost(this.friend, this.got, Clock clock) : super(now: clock.now);
  final Account friend;
  final List<String> got;

  @override
  Future<FriendRecords> friendRecords() async => (
    all: [(address: '+15551230001', on: true, stands: Stands.yes, id: friend.id, others: const <String>[])],
    listed: const <String>[],
    blocked: const <String>[],
  );

  @override
  Future<bool> phoneTextIn({required String address, required String words, required int at, required String id, String? tune}) async {
    got.add(id);
    return true;
  }

  @override
  void friendTyping({required String address, required String id, required bool on, bool? here, required int at}) {
    got.add(id);
  }
}

/// One device as the app sets it up: a switchboard that opens what comes, over what is kept.
class _Here {
  _Here(this.account, this.friend, this.clock, this.secrets, this.kept, {String? device}) : device = device ?? '5' * 32;
  final Account account, friend;
  final Clock clock;
  final String device;
  final MemoryFsStore secrets;
  final _Kept kept;
  final book = Book();
  late final BusCarrier hub;
  late final Switchboard board;
  final got = <String>[];

  Future<_Here> open() async {
    hub = BusCarrier(Bus(), account.id);
    final seat = _SeenHost(friend, got, clock);
    board = Switchboard(me: account.id, peers: book, carriers: [hub], core: seat, device: device, secrets: secrets, kept: kept.kept, keep: kept.write);
    await board.unlock();
    board.received.listen((it) => got.add(it.envelope.id));
    await seat.running.friendsBegin(true, (up: true, relay: '', device: null));
    await seat.running.settled;
    await board.start();
    return this;
  }

  /// The app gone all at once, nothing written as it went, and started again over what was kept but [without] these.
  Future<_Here> crashed([bool Function(String name)? without]) async {
    final next = _Here(account, friend, clock, MemoryFsStore()..kept.addAll(secrets.kept), kept.left()..kept.removeWhere((name, _) => without?.call(name) ?? false), device: device);
    next.book.all.addAll(book.all);
    return next.open();
  }

  /// The same where time passes only as [async] is told to.
  _Here again(FakeAsync async, [bool Function(String name)? without]) {
    late _Here next;
    unawaited(crashed(without).then((n) => next = n));
    async.flushMicrotasks();
    return next;
  }
}

/// The two accounts, the packets between them (sealed once, for every test here), and the lists at the size the owner's
/// app has them.
class _World {
  final me = Account('Matt'), friend = Account('Ann');
  final secrets = MemoryFsStore();
  late final Uint8List pairKey = NetCrypto.netKey(NetCrypto.conversationKey(me.keys, friend.keys.public)!);
  late final KeptPrekey own;
  String get prekey => own.id;

  /// Nine in the morning, so that no test's few minutes cross the end of a day.
  static final morning = DateTime.utc(2026, 12, 21, 9);
  static final day = morning.millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
  static final dayName = '${_days}_$day';

  Future<void> make() async {
    final clock = Clock()..t = morning;
    final board = Switchboard(me: me.id, peers: Book(), carriers: const [], now: clock.now, device: '5' * 32, secrets: secrets);
    await board.unlock();
    await board.dispose();
    own = KeptPrekey.newest('5' * 32, secrets.kept[Switchboard.secretsName]);
  }

  /// [n] made-up names, no two alike: a one-off key's or an envelope's tag, sixteen hex digits.
  static List<String> tags(int n, {String first = 'a'}) => [for (var i = 0; i < n; i++) '$first${i.toRadixString(16).padLeft(15, '0')}'];

  /// The lists as a device in daily use has them: 5,000 one-off keys (the most kept) and 2,500 envelopes today.
  _Kept full() => _Kept()
    ..kept.addAll({
      _keys: jsonEncode([for (final t in tags(5000)) [t, prekey]]),
      'fs_passed': '{}',
      _days: jsonEncode([day - 1, day]),
      '${_days}_${day - 1}': tags(2500, first: 'b').join(),
      dayName: tags(2500, first: 'c').join(),
    });

  _Here here(Clock clock, {_Kept? kept}) {
    final h = _Here(me, friend, clock, MemoryFsStore()..kept.addAll(secrets.kept), kept ?? full());
    h.book.all[friend.id] = Peer(id: friend.id, key: pairKey, name: friend.name);
    h.book.all[me.id] = Peer(id: me.id, key: me.mineKey);
    return h;
  }

  /// [e] as a device of [from] seals it for this one, forward secret.
  Uint8List packet(Envelope e, {Account? from}) {
    final by = from ?? friend;
    return secretPacket(from: by.id, to: me.id, key: by == me ? me.mineKey : pairKey, clear: e.encode(), readers: [own.reader()]);
  }

  /// The tag the one-off key of the packet [p] is known by, and the one the envelope [e] of [by] is.
  static String keyTag(Uint8List p) => NetCrypto.hex(NetCrypto.sha256(Packet.parse(p)!.payload.sublist(1, 34)).sublist(0, 8));
  static String nameTag(Account by, Envelope e) => NetCrypto.hex(NetCrypto.sha256(utf8.encode('${by.id}:${e.id}')).sublist(0, 8));

  /// The two short lists as [sent] by the friend leave them.
  Map<String, String> short(Iterable<(Envelope, Uint8List)> sent, {int? on}) => {
        _newKeys: jsonEncode([for (final (_, p) in sent) [keyTag(p), prekey]]),
        _newNames: '${on ?? day}:${[for (final (e, _) in sent) nameTag(friend, e)].join()}',
      };

  /// Three hundred messages from a friend, each two seconds and a bit after the last.
  late final List<(Envelope, Uint8List)> words = [
    for (var i = 0; i < 300; i++)
      () {
        final e = Envelope(kind: 'text', body: {'t': 'message $i'}, at: morning.millisecondsSinceEpoch, ack: false);
        return (e, packet(e));
      }(),
  ];
}

/// Passes [by] on the test's clock and on the timers', together.
void _pass(FakeAsync async, Clock clock, Duration by) {
  clock.pass(by);
  async.elapse(by);
}

/// What a computer's store writes to its disk: after each save, whichever of its files changed, whole, as it writes them
/// (lib/desktop/store.dart: a new file beside the old one, renamed over it).
class _Disk {
  _Disk(this.dir);
  final Directory dir;
  final Map<String, String> _had = {};
  int bytes = 0, whole = 0, small = 0;

  void look({bool count = true}) {
    for (final f in dir.listSync().whereType<File>()) {
      final name = f.uri.pathSegments.last;
      if (!name.startsWith('prefs') || !name.endsWith('.json')) continue;
      final text = f.readAsStringSync();
      if (_had[name] == text) continue;
      _had[name] = text;
      if (!count) continue;
      bytes += f.lengthSync();
      name == 'prefs.json' ? whole++ : small++;
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _World world;

  setUpAll(() async {
    world = _World();
    await world.make();
  });

  /// [body] run where time passes only as it is told to, once what it needs is open.
  void at(_Here h, void Function(FakeAsync async, _Here h) body) => fakeAsync((async) {
        unawaited(h.open());
        async.flushMicrotasks();
        h.kept.again();
        body(async, h);
      });

  /// That what [h] leaves behind is known to the next run for what came before, by either list alone, each of the friend's
  /// [sent].
  void known(FakeAsync async, _Here h, Iterable<(Envelope, Uint8List)> sent) {
    for (final without in [_ofKeys, _ofNames]) {
      final next = h.again(async, without);
      for (final (_, p) in sent) {
        next.hub.take(p, from: world.friend.id);
      }
      async.flushMicrotasks();
      expect(next.got, isEmpty, reason: 'by the list of ${without == _ofKeys ? 'envelopes' : 'one-off keys'}');
    }
  }

  /// Hands [h] the first [n] of the friend's messages, the next one 2.1 seconds after the last: each is a save of its own.
  void hear(FakeAsync async, _Here h, int n, {int from = 0}) {
    for (final (_, p) in world.words.skip(from).take(n)) {
      h.hub.take(p, from: world.friend.id);
      async.flushMicrotasks();
      _pass(async, h.clock, const Duration(milliseconds: 2100));
      h.kept.next();
    }
  }

  group('seen1, both lists written whole for each envelope', () {
    test('two hundred messages, each two seconds after the last, on a device in daily use', () {
      final clock = Clock()..t = _World.morning;
      at(world.here(clock), (async, h) {
        hear(async, h, 200);
        expect(h.got, hasLength(200));
        expect(h.got, world.words.take(200).map((pair) => pair.$1.id));
        final big = [_keys, _World.dayName].fold(0, (n, name) => n + (h.kept.times[name] ?? 0));
        _perf('seen1', 'characters given to the store for 200 messages, each a save of its own (5,000 one-off keys and 2,500 envelopes of the day held)', h.kept.bytes, 'characters');
        _perf('seen1', 'times one of the two whole lists was written for those 200 messages', big, 'writes');
        _perf('seen1', 'writes of any kind for those 200 messages', h.kept.written, 'writes');
        expect(big, 0, reason: 'only the short lists are written as messages come');
        expect(h.kept.written, lessThanOrEqualTo(400), reason: 'the two short lists, once for each save');
        expect(h.kept.bytes, lessThan(1100000));
        final sent = world.words.take(200).toList();
        expect({for (final n in [_newKeys, _newNames]) n: h.kept.kept[n]}, world.short(sent));
        // The app gone with nothing more written: every one of them is refused by either list, and none is handed over.
        known(async, h, sent);
        // One not come before is: the lists refuse nothing else.
        final next = h.again(async);
        hear(async, next, 1, from: 200);
        expect(next.got.single, world.words[200].$1.id);
      });
    });

    test('full, a short list goes into its whole one; an app gone at any write of that has forgotten nothing', () {
      final before = world.words.take(256).toList(), last = world.words[256];
      // As it is on most days, and with no file for the day yet: the list of days is written too.
      for (final start in [world.full(), world.full()..kept.remove(_World.dayName)..kept[_days] = '[${_World.day - 1}]']) {
        start.kept.addAll(world.short(before));
        final held = start.kept[_World.dayName] ?? '';
        for (var writes = 0, done = false; !done; writes++) {
          final clock = Clock()..t = _World.morning;
          at(world.here(clock, kept: start.left()), (async, h) {
            h.kept.takes = writes;
            hear(async, h, 1, from: 256);
            expect(h.got, hasLength(1));
            done = h.kept.takes! > 0;
            known(async, h, before);
            if (!done) return;
            // All of it written: the whole lists are as they were always written, character for character, the oldest
            // one-off keys gone for the new, and the short ones are empty.
            known(async, h, [last]);
            expect(h.kept.kept[_keys], jsonEncode([for (final t in _World.tags(5000).skip(257)) [t, world.prekey], for (final (_, p) in [...before, last]) [_World.keyTag(p), world.prekey]]));
            expect(h.kept.kept[_World.dayName], held + [for (final (e, _) in [...before, last]) _World.nameTag(world.friend, e)].join());
            expect(h.kept.kept[_days], jsonEncode([_World.day - 1, _World.day]));
            expect([h.kept.kept[_newKeys], h.kept.kept[_newNames]], ['', '']);
          });
        }
      }
    });

    test('at the end of a day the short list goes into that day\'s file, whether or not the app was open then', () {
      for (final open in [true, false]) {
        final clock = Clock()..t = DateTime.utc(2026, 12, 21, 23, 59, 50);
        at(world.here(clock), (async, first) {
          hear(async, first, 3);
          var h = first;
          if (!open) h = h.again(async);
          _pass(async, clock, const Duration(minutes: 1));
          hear(async, h, 1, from: 3);
          expect(h.kept.kept[_World.dayName], _World.tags(2500, first: 'c').join() + [for (final (e, _) in world.words.take(3)) _World.nameTag(world.friend, e)].join());
          expect(h.kept.kept[_newNames], world.short([world.words[3]], on: _World.day + 1)[_newNames]);
          known(async, h, world.words.take(4));
        });
      }
    });

    test('a short list of a day past forty is dropped, and one of a day ahead (the clock set back) is not', () {
      final (e, p) = world.words.first;
      for (final (off, there) in [(-41, false), (-40, true), (5, true)]) {
        final clock = Clock()..t = _World.morning;
        final start = world.full()..kept[_newNames] = world.short([world.words.first], on: _World.day + off)[_newNames]!;
        at(world.here(clock, kept: start), (async, h) {
          // Dropped, it is emptied too; kept, it goes into its own day's file with the next envelope.
          hear(async, h, there ? 1 : 0, from: 1);
          _pass(async, clock, const Duration(milliseconds: 2100));
          expect(h.kept.kept['${_days}_${_World.day + off}'], there ? _World.nameTag(world.friend, e) : null);
          expect(h.kept.kept[_newNames], there ? world.short([world.words[1]])[_newNames] : '');
          final next = h.again(async, _ofKeys);
          next.hub.take(p, from: world.friend.id);
          async.flushMicrotasks();
          expect(next.got, hasLength(there ? 0 : 1));
        });
      }
    });

    test('a build from before that ran in between: what it knew and what it didn\'t are both known after', () {
      final clock = Clock()..t = _World.morning;
      at(world.here(clock), (async, h) {
        hear(async, h, 3);
        // That build reads the whole lists alone, and writes them again with what came to it.
        final kept = h.kept.left();
        final (e, p) = world.words[3];
        kept.kept[_keys] = jsonEncode([for (final t in _World.tags(5000).skip(1)) [t, world.prekey], [_World.keyTag(p), world.prekey]]);
        kept.kept[_World.dayName] = kept.kept[_World.dayName]! + _World.nameTag(world.friend, e);
        late _Here next;
        unawaited(world.here(clock, kept: kept).open().then((n) => next = n));
        async.flushMicrotasks();
        known(async, next, world.words.take(4));
      });
    });

    test('what a deleted prekey opened leaves both lists of one-off keys, and signing out leaves neither anything', () {
      final clock = Clock()..t = _World.morning;
      at(world.here(clock), (async, h) {
        hear(async, h, 3);
        expect(h.kept.kept[_newKeys], isNotEmpty);
        clock.pass(const Duration(days: 38));
        unawaited(h.board.send(h.book.all[world.friend.id]!, Envelope(kind: 'text', ack: false)));
        async.flushMicrotasks();
        _pass(async, clock, const Duration(milliseconds: 2100));
        expect([h.kept.kept[_keys], h.kept.kept[_newKeys]], ['[]', '']);
      });
      final again = Clock()..t = _World.morning;
      at(world.here(again), (async, h) {
        hear(async, h, 3);
        h.hub.take(world.words[3].$2, from: world.friend.id);
        async.flushMicrotasks();
        unawaited(h.board.forget());
        async.flushMicrotasks();
        expect(h.kept.kept.values.where((v) => v.isNotEmpty), isEmpty);
        _pass(async, again, const Duration(minutes: 6));
        expect(h.kept.kept.values.where((v) => v.isNotEmpty), isEmpty, reason: 'nothing that waited is written after');
      });
    });

    test('what a deleted prekey opened pushes nothing out where the app was gone before the short list was written without it', () {
      // The whole list had been: without those three, and full again with what came since.
      final clock = Clock()..t = _World.morning, start = world.full(), whole = start.kept[_keys];
      start.kept[_newKeys] = jsonEncode([for (final t in _World.tags(3, first: 'd')) [t, 'deleted0']]);
      at(world.here(clock, kept: start), (async, h) {
        // The next that comes pushes out the oldest one, as ever, and is alone on the short list.
        hear(async, h, 1);
        expect(h.kept.kept[_keys], whole);
        expect(h.kept.kept[_newKeys], world.short(world.words.take(1))[_newKeys]);
      });
    });

    test('three hundred, on a paired computer: what its store writes to the disk', () async {
      final clock = Clock()..t = _World.morning;
      late List<List<(String, String)>> saves;
      final start = world.full();
      at(world.here(clock, kept: start.left()), (async, h) {
        hear(async, h, 300);
        expect(h.got, hasLength(300));
        saves = [for (final s in h.kept.saves) if (s.isNotEmpty) s];
      });

      // The same writes, save by save, given to the store the app gives the lists on a paired computer: its choices.
      final dir = Directory.systemTemp.createTempSync('perf-seen-');
      final calls = Sms.calls;
      try {
        final store = DeskStore(dir);
        await store.savePrefs({...start.kept, 'theme': 'dark', 'everything_else': 'q' * 2000000});
        final bridge = LinkCalls(PhoneLink(store: MemoryStore(), name: 'A Mac', app: '0.15.15'), store);
        await bridge.init();
        Sms.calls = bridge;
        final app = AppState();
        await app.load();
        final lists = Net.listsStoreForTest(app);
        final disk = _Disk(dir)..look(count: false);
        for (final s in saves) {
          for (final (name, value) in s) {
            await lists.write(name, value);
          }
          await store.flushPrefs();
          disk.look();
        }
        _perf('seen1', 'bytes a paired computer writes to its disk for 300 messages, each a save of its own (its other choices are 2 MB)', disk.bytes, 'bytes');
        _perf('seen1', 'times all of its choices were written for those 300 messages', disk.whole, 'writes');
        expect(disk.bytes, lessThan(15000000));
        // Once as a short list was full (both here, at the same message), so that its whole list isn't written again
        // with every envelope after; and once at the start, as before.
        expect(disk.whole, lessThanOrEqualTo(3));
        // Whichever way it was written, everything is there when the computer starts again.
        final back = await DeskStore(dir).prefs();
        final again = await world.here(clock, kept: _Kept()..kept.addAll(back)).open();
        for (final (_, p) in world.words) {
          again.hub.take(p, from: world.friend.id);
        }
        await pumpEventQueue();
        expect(again.got, isEmpty);
      } finally {
        Sms.calls = calls;
        dir.deleteSync(recursive: true);
      }
    });

    test('a hundred devices heard in one turn, as a reconnect brings them', () {
      final clock = Clock()..t = _World.morning;
      final offered = [
        for (var i = 0; i < 100; i++) (peer: Peer(id: NetCrypto.hex(NetCrypto.randomBytes(16)), key: NetCrypto.randomBytes(32)), device: NetCrypto.hex(NetCrypto.randomBytes(16))),
      ];
      final here = world.here(clock);
      for (final o in offered) {
        here.book.all[o.peer.id] = o.peer;
      }
      at(here, (async, h) {
        for (final o in offered) {
          h.hub.take(offerPacket(from: o.peer.id, key: o.peer.key!, device: o.device, made: _World.morning.millisecondsSinceEpoch), from: o.peer.id);
        }
        async.flushMicrotasks();
        _pass(async, clock, const Duration(milliseconds: 2100));
        _perf('seen1', 'times everything others\' devices offered was written, for 100 devices heard in one turn', h.kept.times[_offers] ?? 0, 'writes');
        _perf('seen1', 'characters of it given to the store for those 100 devices', h.kept.size[_offers] ?? 0, 'characters');
        expect(h.kept.times[_offers], 1);
        // Kept, all of them, two seconds after.
        expect(keptDevices(h.kept.kept[_offers]), {for (final o in offered) o.peer.id: {o.device}});
      });
    });
  });

  group('seen2, signals that pass written as soon as a message', () {
    test('a hundred beats of another computer ready for tasks, thirty seconds apart', () {
      final clock = Clock()..t = _World.morning;
      final beats = [
        for (var i = 0; i < 100; i++)
          () {
            final e = Envelope(kind: 'claude-dm', body: const {'here': {'w': 'Studio'}}, at: _World.morning.millisecondsSinceEpoch, ack: false);
            return (e, world.packet(e, from: world.me));
          }(),
      ];
      at(world.here(clock), (async, h) {
        for (final (_, p) in beats) {
          h.hub.take(p, from: world.me.id);
          async.flushMicrotasks();
          _pass(async, clock, const Duration(seconds: 30));
        }
        expect(h.got, hasLength(100));
        _perf('seen2', 'writes for 100 beats of another computer ready for tasks, 30 seconds apart', h.kept.written, 'writes');
        _perf('seen2', 'characters given to the store for those 100 beats', h.kept.bytes, 'characters');
        expect(h.kept.written, lessThanOrEqualTo(40));
        expect(h.kept.bytes, lessThan(100000));
        // None is forgotten: every one of them is still known for a second copy by the run after this one.
        _pass(async, clock, const Duration(minutes: 6));
        final next = h.again(async);
        for (final (_, p) in beats) {
          next.hub.take(p, from: world.me.id);
        }
        async.flushMicrotasks();
        expect(next.got, isEmpty);
      });
    });

    test('a friend typing for a minute, a signal every three seconds', () {
      final clock = Clock()..t = _World.morning;
      final typing = [
        for (var i = 0; i < 20; i++) world.packet(Envelope(kind: 'typing', body: const {'on': true}, at: _World.morning.millisecondsSinceEpoch, ack: false)),
      ];
      at(world.here(clock), (async, h) {
        for (final p in typing) {
          h.hub.take(p, from: world.friend.id);
          async.flushMicrotasks();
          _pass(async, clock, const Duration(seconds: 3));
        }
        expect(h.got, hasLength(20));
        expect(h.got, everyElement(world.friend.id));
        _pass(async, clock, const Duration(minutes: 6));
        _perf('seen2', 'writes for a friend typing for a minute, a signal every 3 seconds', h.kept.written, 'writes');
        _perf('seen2', 'characters given to the store for that minute', h.kept.bytes, 'characters');
        expect(h.kept.written, lessThanOrEqualTo(2));
      });
    });

    test('a message between two beats is written two seconds after it came, and the beats with it', () {
      final clock = Clock()..t = _World.morning;
      final beat = Envelope(kind: 'claude-dm', body: const {'here': {'w': 'Studio'}}, at: _World.morning.millisecondsSinceEpoch, ack: false);
      at(world.here(clock), (async, h) {
        h.hub.take(world.packet(beat, from: world.me), from: world.me.id);
        async.flushMicrotasks();
        _pass(async, clock, const Duration(seconds: 30));
        expect(h.kept.written, 0, reason: 'a beat alone waits');
        final (word, packet) = world.words.first;
        h.hub.take(packet, from: world.friend.id);
        async.flushMicrotasks();
        _pass(async, clock, const Duration(milliseconds: 1900));
        expect(h.kept.written, 0);
        _pass(async, clock, const Duration(milliseconds: 200));
        final next = h.again(async)..hub.take(world.packet(beat, from: world.me), from: world.me.id);
        async.flushMicrotasks();
        expect(next.got, isEmpty, reason: 'come again after the start, it is not handed over twice');
        known(async, h, [(word, packet)]);
      });
      // Nor does a beat that comes just after a message make it wait.
      at(world.here(clock..t = _World.morning), (async, h) {
        h.hub.take(world.words.first.$2, from: world.friend.id);
        async.flushMicrotasks();
        _pass(async, clock, const Duration(seconds: 1));
        h.hub.take(world.packet(beat, from: world.me), from: world.me.id);
        async.flushMicrotasks();
        _pass(async, clock, const Duration(milliseconds: 1100));
        known(async, h, [world.words.first]);
      });
    });

    test('what waits is written as the app is put away and as the routes stop, and nothing of it later', () async {
      final me = NetKeys.generate(), key = NetCrypto.netKey(NetCrypto.conversationKey(me, world.friend.keys.public)!);
      final secrets = <String, String>{};
      const channel = MethodChannel('ghost_messaging/sms');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        final a = call.arguments is Map ? call.arguments as Map : const {};
        switch (call.method) {
          case 'netIdentity':
            return {'id': me.id, 'key': base64Encode(me.public)};
          case 'netSign':
            return NetCrypto.sign(me, (a['message'] as List).cast<int>());
          case 'netPeers':
            return [
              {'id': world.friend.id, 'address': '@ann', 'key': key},
            ];
          case 'netSmsDrain' || 'e2eList':
            return const <Object>[];
          case 'secretKeep':
            secrets['${a['name']}'] = '${a['value'] ?? ''}';
          case 'secretRead':
            return secrets['${a['name']}'];
        }
        return null;
      });
      addTearDown(() async {
        await Net.instance.shutdown();
        Net.instance.setAway(false);
        messenger.setMockMethodCallHandler(channel, null);
      });
      final app = AppState(), hub = PlainCarrier('hub');
      await Net.instance.start(app, carriers: [hub]);
      final board = Net.instance.board!;
      final heard = <String>[];
      board.received.listen((r) => heard.add(r.envelope.kind));
      Uint8List typing() => secretPacket(
            from: world.friend.id,
            to: me.id,
            key: key,
            clear: Envelope(kind: 'claude-dm-live', body: const {'s': 'Reading'}, ack: false).encode(),
            readers: [KeptPrekey.newest(Net.instance.deviceName, secrets[Switchboard.secretsName]).reader()],
          );
      Future<void> comes() async {
        final n = heard.length;
        hub.take(typing(), from: world.friend.id);
        for (var i = 0; i < 1000 && heard.length == n; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        expect(heard, hasLength(n + 1));
      }

      int keys() => (jsonDecode(switch (app.choice(_newKeys, '')) { '' => '[]', final t => t }) as List).length;
      int names() => app.choice(_newNames, '').length ~/ 16;
      await comes();
      expect([keys(), names()], [0, 0]);
      Net.instance.setAway(true);
      await pumpEventQueue();
      expect([keys(), names()], [1, 1]);
      await comes();
      expect([keys(), names()], [1, 1]);
      await Net.instance.shutdown();
      expect([keys(), names()], [2, 2]);
      // The routes that stopped write no more, whatever still comes: the next ones have the lists.
      hub.take(typing(), from: world.friend.id);
      await pumpEventQueue();
      expect([keys(), names()], [2, 2]);
    });
  });
}
