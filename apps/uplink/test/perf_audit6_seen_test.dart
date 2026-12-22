import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/desktop/link/link.dart' show PhoneLink;
import 'package:ghost_messaging/desktop/remote.dart';
import 'package:ghost_messaging/desktop/store.dart';
import 'package:ghost_messaging/net/carrier.dart';
import 'package:ghost_messaging/net/crypto.dart';
import 'package:ghost_messaging/net/forward_secrecy.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/net/packet.dart';
import 'package:ghost_messaging/net/seen.dart';
import 'package:ghost_messaging/net/switchboard.dart';
import 'package:ghost_messaging/sms.dart';

import 'desk_link_test.dart' show MemoryStore;
import 'forward_secrecy_test.dart' show Account, Book, Bus, BusCarrier, Clock;
import 'support/direct_world.dart' show PlainCarrier;

// The sixth performance audit, second pass, batch "seen": what it costs to remember that an envelope came, in the two
// lists a replay is known by (packages/uplink_crypto/lib/forward_secrecy.dart and seen.dart), which the app keeps with
// its choices (lib/net/net.dart).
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

/// A store that takes its time: each write lands ten milliseconds after the one before it, as a secret store's do.
class _Slow extends MemoryFsStore {
  Future<void> _last = Future.value();

  @override
  Future<void> write(String name, String value) => _last = _last.then((_) => Future<void>.delayed(const Duration(milliseconds: 10))).then((_) => super.write(name, value));

  /// What stands in it that says anything.
  Map<String, String> get says => {for (final e in kept.entries) if (e.value.isNotEmpty) e.key: e.value};
}

/// One device as the app sets it up: forward secrecy and the list of envelopes seen over one store, and a switchboard
/// that opens what comes and asks them both.
class _Here {
  _Here(this.account, this.clock, this.secrets, this.kept, {String? device}) : device = device ?? '5' * 32;
  final Account account;
  final Clock clock;
  final String device;
  final MemoryFsStore secrets;
  final _Kept kept;
  final book = Book();
  late final ForwardSecrecy fs;
  late final SeenEnvelopes seen;
  late final BusCarrier hub;
  late final Switchboard board;
  final got = <Received>[];

  Future<_Here> open() async {
    fs = ForwardSecrecy(device: device, secrets: secrets, plain: kept, now: clock.now);
    await fs.load();
    seen = SeenEnvelopes(store: kept, now: clock.now);
    await seen.load();
    hub = BusCarrier(Bus(), account.id);
    board = Switchboard(me: account.id, peers: book, carriers: [hub], now: clock.now, fs: fs, seen: seen);
    board.received.listen(got.add);
    await board.start();
    return this;
  }

  /// The app gone all at once, nothing written as it went, and started again over what was kept.
  Future<_Here> crashed() async {
    final next = _Here(account, clock, MemoryFsStore()..kept.addAll(secrets.kept), kept.left(), device: device);
    next.book.all.addAll(book.all);
    return next.open();
  }

  /// The same where time passes only as [async] is told to.
  _Here again(FakeAsync async) {
    late _Here next;
    unawaited(crashed().then((n) => next = n));
    async.flushMicrotasks();
    return next;
  }
}

/// The list of envelopes seen as it was kept until this audit, to hold the new way to: each day whole, two seconds after
/// something came.
class _Whole {
  _Whole(this.now);
  final DateTime Function() now;
  Map<int, Set<String>> _days = {}, _kept = {};
  Timer? _timer;

  int get _today => now().millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
  bool had(String name) => _days.values.any((d) => d.contains(name));

  bool take(String name) {
    if (had(name)) return false;
    (_days[_today] ??= {}).add(name);
    _timer ??= Timer(const Duration(seconds: 2), save);
    return true;
  }

  void save() {
    _timer?.cancel();
    _timer = null;
    _days.removeWhere((d, _) => _today - d > 40);
    _kept = {for (final e in _days.entries) e.key: {...e.value}};
  }

  /// The app gone, and started again.
  void again() {
    _timer?.cancel();
    _timer = null;
    _kept.removeWhere((d, _) => _today - d > 40);
    _days = {for (final e in _kept.entries) e.key: {...e.value}};
  }

  Map<int, int> get sizes => {for (final e in _days.entries) e.key: e.value.length};
}

/// The two accounts, the packets between them (sealed once, for every test here), and the lists at the size the owner's
/// app has them.
class _World {
  final me = Account('Matt'), friend = Account('Ann');
  final secrets = MemoryFsStore();
  late final Uint8List pairKey = NetCrypto.netKey(NetCrypto.conversationKey(me.keys, friend.keys.public)!);
  late final String prekey;
  late final FsBundle bundle;

  /// Nine in the morning, so that no test's few minutes cross the end of a day.
  static final morning = DateTime.utc(2026, 12, 21, 9);
  static final day = morning.millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
  static final dayName = '${SeenEnvelopes.name}_$day';

  Future<void> make() async {
    final clock = Clock()..t = morning;
    final fs = ForwardSecrecy(device: '5' * 32, secrets: secrets, plain: MemoryFsStore(), now: clock.now);
    await fs.load();
    prekey = fs.heldPrekeys.single;
    bundle = fs.bundle!;
  }

  /// [n] made-up names, no two alike: a one-off key's or an envelope's tag, sixteen hex digits.
  static List<String> tags(int n, {String first = 'a'}) => [for (var i = 0; i < n; i++) '$first${i.toRadixString(16).padLeft(15, '0')}'];

  /// The lists as a device in daily use has them: 5,000 one-off keys (the most kept) and 2,500 envelopes today.
  _Kept full() => _Kept()
    ..kept.addAll({
      ForwardSecrecy.seenName: jsonEncode([for (final t in tags(5000)) [t, prekey]]),
      ForwardSecrecy.passedName: '{}',
      SeenEnvelopes.name: jsonEncode([day - 1, day]),
      '${SeenEnvelopes.name}_${day - 1}': tags(2500, first: 'b').join(),
      dayName: tags(2500, first: 'c').join(),
    });

  _Here here(Clock clock, {_Kept? kept}) {
    final h = _Here(me, clock, MemoryFsStore()..kept.addAll(secrets.kept), kept ?? full());
    h.book.all[friend.id] = Peer(id: friend.id, key: pairKey, name: friend.name);
    h.book.all[me.id] = Peer(id: me.id, key: me.mineKey);
    return h;
  }

  /// [e] as a device of [from] seals it for this one, forward secret.
  Uint8List packet(Envelope e, {Account? from}) {
    final by = from ?? friend;
    return Packet.wrap(from: by.id, sealed: true, fs: true, payload: ForwardSecrecy.seal(from: by.id, to: me.id, pairKey: by == me ? me.mineKey : pairKey, clear: e.encode(), targets: [bundle]));
  }

  /// The tag the one-off key of the packet [p] is known by, and the one the envelope [e] of [by] is.
  static String keyTag(Uint8List p) => NetCrypto.hex(NetCrypto.sha256(Packet.parse(p)!.payload.sublist(1, 34)).sublist(0, 8));
  static String nameTag(Account by, Envelope e) => NetCrypto.hex(NetCrypto.sha256(utf8.encode('${by.id}:${e.id}')).sublist(0, 8));

  /// The two short lists as [sent] by the friend leave them.
  Map<String, String> short(Iterable<(Envelope, Uint8List)> sent, {int? on}) => {
        ForwardSecrecy.tailName: jsonEncode([for (final (_, p) in sent) [keyTag(p), prekey]]),
        SeenEnvelopes.tailName: '${on ?? day}:${[for (final (e, _) in sent) nameTag(friend, e)].join()}',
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
    ForwardSecrecy.offThread = false;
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

  /// That [h] knows each of the friend's [sent] for one that came before, by either list alone.
  void known(_Here h, Iterable<(Envelope, Uint8List)> sent) {
    for (final (e, p) in sent) {
      expect(h.fs.open(from: world.friend.id, to: world.me.id, pairKey: world.pairKey, payload: Packet.parse(p)!.payload).result, FsResult.replay);
      expect(h.seen.take('${world.friend.id}:${e.id}', e.at, aged: false), Seen.before);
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
        final big = [ForwardSecrecy.seenName, _World.dayName].fold(0, (n, name) => n + (h.kept.times[name] ?? 0));
        _perf('seen1', 'characters given to the store for 200 messages, each a save of its own (5,000 one-off keys and 2,500 envelopes of the day held)', h.kept.bytes, 'characters');
        _perf('seen1', 'times one of the two whole lists was written for those 200 messages', big, 'writes');
        _perf('seen1', 'writes of any kind for those 200 messages', h.kept.written, 'writes');
        expect(big, 0, reason: 'only the short lists are written as messages come');
        expect(h.kept.written, lessThanOrEqualTo(400), reason: 'the two short lists, once for each save');
        expect(h.kept.bytes, lessThan(1100000));
        final sent = world.words.take(200).toList();
        expect({for (final n in [ForwardSecrecy.tailName, SeenEnvelopes.tailName]) n: h.kept.kept[n]}, world.short(sent));
        // The app gone with nothing more written: every one of them is refused by either list, and none is handed over.
        final next = h.again(async);
        known(next, sent);
        for (final (_, p) in sent.take(20)) {
          next.hub.take(p, from: world.friend.id);
        }
        async.flushMicrotasks();
        expect(next.got, isEmpty);
        // One not come before is: the lists refuse nothing else.
        hear(async, next, 1, from: 200);
        expect(next.got.single.envelope.id, world.words[200].$1.id);
      });
    });

    test('full, a short list goes into its whole one; an app gone at any write of that has forgotten nothing', () {
      final before = world.words.take(256).toList(), last = world.words[256];
      // As it is on most days, and with no file for the day yet: the list of days is written too.
      for (final start in [world.full(), world.full()..kept.remove(_World.dayName)..kept[SeenEnvelopes.name] = '[${_World.day - 1}]']) {
        start.kept.addAll(world.short(before));
        final held = start.kept[_World.dayName] ?? '';
        for (var writes = 0, done = false; !done; writes++) {
          final clock = Clock()..t = _World.morning;
          at(world.here(clock, kept: start.left()), (async, h) {
            h.kept.takes = writes;
            hear(async, h, 1, from: 256);
            expect(h.got, hasLength(1));
            done = h.kept.takes! > 0;
            final next = h.again(async);
            for (final (e, _) in before) {
              expect(next.seen.had('${world.friend.id}:${e.id}'), isTrue, reason: 'gone after $writes writes');
            }
            known(next, [before.first, before[100], before.last]);
            if (!done) return;
            // All of it written: the whole lists are as they were always written, character for character, the oldest
            // one-off keys gone for the new, and the short ones are empty.
            known(next, [last]);
            expect(h.kept.kept[ForwardSecrecy.seenName], jsonEncode([for (final t in _World.tags(5000).skip(257)) [t, world.prekey], for (final (_, p) in [...before, last]) [_World.keyTag(p), world.prekey]]));
            expect(h.kept.kept[_World.dayName], held + [for (final (e, _) in [...before, last]) _World.nameTag(world.friend, e)].join());
            expect(h.kept.kept[SeenEnvelopes.name], jsonEncode([_World.day - 1, _World.day]));
            expect([h.kept.kept[ForwardSecrecy.tailName], h.kept.kept[SeenEnvelopes.tailName]], ['', '']);
          });
        }
      }
    });

    test('the lists written whole hold what the short ones did, and those are empty', () {
      final clock = Clock()..t = _World.morning, sent = world.words.take(5).toList();
      at(world.here(clock), (async, h) {
        hear(async, h, 5);
        unawaited(h.fs.flush());
        unawaited(h.seen.flush());
        async.flushMicrotasks();
        expect(h.kept.kept[ForwardSecrecy.seenName], jsonEncode([for (final t in _World.tags(5000).skip(5)) [t, world.prekey], for (final (_, p) in sent) [_World.keyTag(p), world.prekey]]));
        expect(h.kept.kept[_World.dayName], _World.tags(2500, first: 'c').join() + [for (final (e, _) in sent) _World.nameTag(world.friend, e)].join());
        expect([h.kept.kept[ForwardSecrecy.tailName], h.kept.kept[SeenEnvelopes.tailName]], ['', '']);
        known(h.again(async), sent);
      });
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
          expect(h.kept.kept[SeenEnvelopes.tailName], world.short([world.words[3]], on: _World.day + 1)[SeenEnvelopes.tailName]);
          known(h.again(async), world.words.take(4));
        });
      }
    });

    test('a short list of a day past forty is dropped, and one of a day ahead (the clock set back) is not', () {
      final e = world.words.first.$1, name = '${world.friend.id}:${e.id}';
      for (final (off, there) in [(-41, false), (-40, true), (5, true)]) {
        final clock = Clock()..t = _World.morning;
        final start = world.full()..kept[SeenEnvelopes.tailName] = world.short([world.words.first], on: _World.day + off)[SeenEnvelopes.tailName]!;
        at(world.here(clock, kept: start), (async, h) {
          expect(h.seen.had(name), there);
          // Dropped, it is emptied too; kept, it goes into its own day's file with the next envelope.
          hear(async, h, there ? 1 : 0, from: 1);
          _pass(async, clock, const Duration(milliseconds: 2100));
          expect(h.kept.kept['${SeenEnvelopes.name}_${_World.day + off}'], there ? _World.nameTag(world.friend, e) : null);
          expect(h.kept.kept[SeenEnvelopes.tailName], there ? world.short([world.words[1]])[SeenEnvelopes.tailName] : '');
          expect(h.again(async).seen.had(name), there);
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
        kept.kept[ForwardSecrecy.seenName] = jsonEncode([for (final t in _World.tags(5000).skip(1)) [t, world.prekey], [_World.keyTag(p), world.prekey]]);
        kept.kept[_World.dayName] = kept.kept[_World.dayName]! + _World.nameTag(world.friend, e);
        late _Here next;
        unawaited(world.here(clock, kept: kept).open().then((n) => next = n));
        async.flushMicrotasks();
        known(next, world.words.take(4));
      });
    });

    test('what a deleted prekey opened leaves both lists of one-off keys, and signing out leaves neither anything', () {
      final clock = Clock()..t = _World.morning;
      at(world.here(clock), (async, h) {
        hear(async, h, 3);
        expect(h.kept.kept[ForwardSecrecy.tailName], isNotEmpty);
        clock.pass(ForwardSecrecy.keepFor);
        unawaited(h.fs.refresh());
        async.flushMicrotasks();
        _pass(async, clock, const Duration(milliseconds: 2100));
        expect([h.kept.kept[ForwardSecrecy.seenName], h.kept.kept[ForwardSecrecy.tailName]], ['[]', '']);
      });
      final again = Clock()..t = _World.morning;
      at(world.here(again), (async, h) {
        hear(async, h, 3);
        h.hub.take(world.words[3].$2, from: world.friend.id);
        async.flushMicrotasks();
        unawaited(h.fs.wipe());
        unawaited(h.seen.wipe());
        async.flushMicrotasks();
        expect(h.kept.kept.values.where((v) => v.isNotEmpty), isEmpty);
        _pass(async, again, const Duration(minutes: 6));
        expect(h.kept.kept.values.where((v) => v.isNotEmpty), isEmpty, reason: 'nothing that waited is written after');
        final next = h.again(async);
        for (final (e, _) in world.words.take(4)) {
          expect(next.seen.had('${world.friend.id}:${e.id}'), isFalse);
        }
      });
    });

    test('signed out while the list of envelopes is being written, at whatever moment, nothing of it is left, and what comes after is kept', () {
      for (var ms = 0; ms <= 60; ms++) {
        fakeAsync((async) {
          final clock = Clock()..t = _World.morning, kept = _Slow();
          SeenEnvelopes open() {
            final seen = SeenEnvelopes(store: kept, now: clock.now);
            unawaited(seen.load());
            async.flushMicrotasks();
            return seen;
          }

          // One more than the short list has room for: the list of days, the day's file and the short list are written.
          final seen = open(), names = _World.tags(SeenEnvelopes.mostTail + 1);
          for (final name in names) {
            expect(seen.take(name, clock.t.millisecondsSinceEpoch), Seen.fresh);
          }
          _pass(async, clock, Duration(seconds: 2, milliseconds: ms));
          unawaited(seen.wipe());
          _pass(async, clock, const Duration(seconds: 1));
          expect(kept.says, isEmpty, reason: 'signed out $ms ms into the write');
          expect(seen.take(names.first, clock.t.millisecondsSinceEpoch), Seen.fresh);
          _pass(async, clock, const Duration(seconds: 3));
          expect(open().had(names.first), isTrue, reason: 'signed out $ms ms into the write');
        });
      }
    });

    test('a prekey offered as signing out waits for the secret store is not kept for whoever is signed in next', () {
      fakeAsync((async) {
        final clock = Clock()..t = _World.morning, kept = _Kept(), secrets = _Slow()..kept.addAll(world.secrets.kept);
        final fs = ForwardSecrecy(device: '5' * 32, secrets: secrets, plain: kept, now: clock.now);
        unawaited(fs.load());
        async.flushMicrotasks();
        unawaited(fs.wipe());
        _pass(async, clock, const Duration(milliseconds: 5));
        final offer = FsBundle(device: 'd' * 32, prekey: '01020304', key: world.friend.keys.public, made: _World.morning.millisecondsSinceEpoch);
        expect(fs.heard(world.friend.id, offer.toJson()), isTrue);
        expect(secrets.says, isNotEmpty, reason: 'the prekeys are still being deleted');
        _pass(async, clock, const Duration(minutes: 6));
        unawaited(fs.close());
        async.flushMicrotasks();
        expect([secrets.says, kept.kept.values.where((v) => v.isNotEmpty)], [isEmpty, isEmpty]);
      });
    });

    test('what a deleted prekey opened pushes nothing out where the app was gone before the short list was written without it', () {
      // The whole list had been: without those three, and full again with what came since.
      final clock = Clock()..t = _World.morning, start = world.full(), whole = start.kept[ForwardSecrecy.seenName];
      start.kept[ForwardSecrecy.tailName] = jsonEncode([for (final t in _World.tags(3, first: 'd')) [t, 'deleted0']]);
      at(world.here(clock, kept: start), (async, h) {
        // The next that comes pushes out the oldest one, as ever, and is alone on the short list.
        hear(async, h, 1);
        expect(h.kept.kept[ForwardSecrecy.seenName], whole);
        expect(h.kept.kept[ForwardSecrecy.tailName], world.short(world.words.take(1))[ForwardSecrecy.tailName]);
        unawaited(h.fs.flush());
        async.flushMicrotasks();
        expect(h.kept.kept[ForwardSecrecy.seenName], jsonEncode([for (final t in _World.tags(5000).skip(1)) [t, world.prekey], [_World.keyTag(world.words.first.$2), world.prekey]]));
      });
    });

    test('whatever comes and whenever the app stops, the same envelopes are known as when each day was kept whole', () {
      for (var seed = 0; seed < 40; seed++) {
        fakeAsync((async) {
          final rnd = Random(seed), clock = Clock()..t = _World.morning, whole = _Whole(clock.now);
          var kept = _Kept(), seen = SeenEnvelopes(store: kept, now: clock.now);
          unawaited(seen.load());
          async.flushMicrotasks();
          final names = <String>[];
          for (var i = 0; i < 200; i++) {
            switch (rnd.nextInt(20)) {
              case < 11:
                for (var k = rnd.nextInt(seed.isEven ? 4 : 120); k >= 0; k--) {
                  final name = names.isNotEmpty && rnd.nextInt(4) == 0 ? names[rnd.nextInt(names.length)] : 'a:${names.length}';
                  expect(seen.take(name, clock.t.millisecondsSinceEpoch), whole.take(name) ? Seen.fresh : Seen.before);
                  names.add(name);
                }
              case < 15:
                _pass(async, clock, Duration(milliseconds: rnd.nextInt(5000)));
              case 15:
                _pass(async, clock, Duration(hours: rnd.nextInt(80)));
              case 16:
                // The clock set wrong, or right again.
                clock.pass(Duration(days: rnd.nextInt(30) - 12));
              case 17:
                unawaited(seen.flush());
                whole.save();
                async.flushMicrotasks();
              default:
                // Gone at any moment, with whatever had yet to be written.
                kept = kept.left();
                seen = SeenEnvelopes(store: kept, now: clock.now);
                unawaited(seen.load());
                async.flushMicrotasks();
                whole.again();
                for (var k = 1; k <= 100 && k <= names.length; k++) {
                  expect(seen.had(names[names.length - k]), whole.had(names[names.length - k]), reason: 'seed $seed, step $i');
                }
            }
          }
          unawaited(seen.flush());
          whole.save();
          async.flushMicrotasks();
          expect({
            for (final d in jsonDecode(kept.kept[SeenEnvelopes.name] ?? '[]') as List)
              if (kept.kept['${SeenEnvelopes.name}_$d'] case final file? when file.isNotEmpty) d: file.length ~/ 16,
          }, whole.sizes, reason: 'seed $seed');
        });
      }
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
        for (final (e, _) in world.words) {
          expect(again.seen.had('${world.friend.id}:${e.id}'), isTrue);
        }
      } finally {
        Sms.calls = calls;
        dir.deleteSync(recursive: true);
      }
    });

    test('a hundred devices heard in one turn, as a reconnect brings them', () {
      final clock = Clock()..t = _World.morning;
      final offered = [
        for (var i = 0; i < 100; i++)
          (
            peer: NetCrypto.hex(NetCrypto.randomBytes(16)),
            bundle: FsBundle(device: NetCrypto.hex(NetCrypto.randomBytes(16)), prekey: NetCrypto.hex(NetCrypto.randomBytes(4)), key: NetKeys.generate().public, made: _World.morning.millisecondsSinceEpoch, reads: 2).toJson(),
          ),
      ];
      at(world.here(clock), (async, h) {
        for (final o in offered) {
          expect(h.fs.heard(o.peer, o.bundle), isTrue);
        }
        _pass(async, clock, const Duration(milliseconds: 2100));
        _perf('seen1', 'times everything others\' devices offered was written, for 100 devices heard in one turn', h.kept.times[ForwardSecrecy.peersName] ?? 0, 'writes');
        _perf('seen1', 'characters of it given to the store for those 100 devices', h.kept.size[ForwardSecrecy.peersName] ?? 0, 'characters');
        expect(h.kept.times[ForwardSecrecy.peersName], 1);
        // Kept, all of them, two seconds after.
        final next = h.again(async);
        for (final o in offered) {
          expect(next.fs.targets(o.peer), hasLength(1));
        }
        // Someone forgotten is forgotten at once, with what had yet to be written; and what a device says anew beside the
        // same prekey, or no longer (silent past its time), is written as what it offers is.
        h.kept.again();
        expect(h.fs.heard(offered[1].peer, {...offered[1].bundle, 'w': 1}), isFalse);
        h.fs.forget(offered.first.peer);
        async.flushMicrotasks();
        expect(h.kept.times[ForwardSecrecy.peersName], 1);
        final after = h.again(async);
        expect([after.fs.targets(offered.first.peer), after.fs.targets(offered[1].peer).single.wants], [isEmpty, isTrue]);
        _pass(async, clock, const Duration(milliseconds: 2100));
        expect(h.kept.times[ForwardSecrecy.peersName], 1, reason: 'nothing waits any more');
        clock.pass(ForwardSecrecy.useFor);
        expect(h.fs.targets(offered[2].peer), isEmpty);
        expect(h.fs.targets(offered[3].peer), isEmpty);
        _pass(async, clock, const Duration(milliseconds: 2100));
        expect(h.kept.times[ForwardSecrecy.peersName], 2);
        expect((jsonDecode(h.kept.kept[ForwardSecrecy.peersName]!) as Map).keys, isNot(anyOf(contains(offered[2].peer), contains(offered[3].peer))));
      });
      // Heard before what is kept is read, none is written: it would take the place of what is.
      fakeAsync((async) {
        final kept = _Kept()..kept[ForwardSecrecy.peersName] = '{"kept":{}}';
        final fs = ForwardSecrecy(device: '5' * 32, secrets: MemoryFsStore(), plain: kept, now: clock.now);
        fs.heard(offered.first.peer, offered.first.bundle);
        async.elapse(const Duration(minutes: 6));
        expect(kept.written, 0);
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
        final still = [for (final (e, _) in beats) if (next.seen.had('${world.me.id}:${e.id}')) e].length;
        _perf('seen2', 'of those 100 beats, still known for a second copy after the app starts again', still, 'envelopes');
        expect(still, 100);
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
        final next = h.again(async);
        expect(next.seen.had('${world.me.id}:${beat.id}'), isTrue);
        known(next, [(word, packet)]);
        next.hub.take(packet, from: world.friend.id);
        async.flushMicrotasks();
        expect(next.got, isEmpty, reason: 'come again after the start, it is not handed over twice');
      });
      // Nor does a beat that comes just after a message make it wait.
      at(world.here(clock..t = _World.morning), (async, h) {
        h.hub.take(world.words.first.$2, from: world.friend.id);
        async.flushMicrotasks();
        _pass(async, clock, const Duration(seconds: 1));
        h.hub.take(world.packet(beat, from: world.me), from: world.me.id);
        async.flushMicrotasks();
        _pass(async, clock, const Duration(milliseconds: 1100));
        known(h.again(async), [world.words.first]);
      });
    });

    test('which envelopes only pass; what nobody wrote, by which a relay says nothing of it, is as it was', () {
      Envelope e(String kind, [Map<String, dynamic> body = const {}]) => Envelope(kind: kind, body: body, ack: false);
      for (final (envelope, passes, nobody) in [
        (e('typing', {'on': true}), true, true),
        (e('ack', {'i': '1'}), true, true),
        (e('ping'), true, true),
        for (final who in ['claude', 'codex']) ...[
          (e('$who-dm-live', {'s': 'Reading'}), true, false),
          (e('$who-dm', {'here': {'w': 'Studio'}}), true, false),
          (e('$who-dm', {'here': {'w': 'Studio', 'off': 1}}), true, false),
          (e('$who-dm', {'ask': 1}), false, false),
          (e('$who-dm', {'here': {'w': 'Studio'}, 'ask': 1}), false, false),
          (e('$who-dm', {'s': 'Done'}), false, false),
          (e('$who-dm'), false, false),
        ],
        (e('voice', {'t': 'rcs'}), true, false),
        (e('voice', {'t': 'rcq'}), true, false),
        (e('voice', {'t': 'rcc'}), false, false),
        (e('voice', {'t': 'offer'}), false, false),
        (e('voice'), false, false),
        (e('text', {'t': 'here'}), false, false),
        (e('text', {'here': 1}), false, false),
        (e('group', {'do': 'typing'}), false, false),
        (e('fsk'), false, false),
        (e('home'), false, true),
        (e('vouch'), false, true),
        for (final s in ['me', 'bn', 'vo', 'ga']) (e('buddy', {'s': s}), false, true),
        (e('buddy', {'s': 'ask'}), false, false),
      ]) {
        expect([envelope.passing, envelope.nobodyWrote], [passes, nobody], reason: '${envelope.kind} ${envelope.body}');
      }
    });

    test('opened by whoever asks for nothing after, a packet is still written within five minutes', () {
      final clock = Clock()..t = _World.morning;
      final (e, p) = world.words.first;
      at(world.here(clock), (async, h) {
        expect(h.fs.open(from: world.friend.id, to: world.me.id, pairKey: world.pairKey, payload: Packet.parse(p)!.payload).result, FsResult.opened);
        expect(h.seen.take('${world.friend.id}:${e.id}', e.at, aged: false, slow: true), Seen.fresh);
        // What it is remembered by goes on at once; only the writing waits.
        known(h, [(e, p)]);
        _pass(async, clock, const Duration(minutes: 4, seconds: 59));
        expect(h.kept.written, 0);
        _pass(async, clock, const Duration(seconds: 2));
        expect(h.kept.written, 2);
        known(h.again(async), [(e, p)]);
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
      final board = Net.instance.board!, fs = board.fs!;
      final heard = <String>[];
      board.received.listen((r) => heard.add(r.envelope.kind));
      Uint8List typing() => Packet.wrap(
            from: world.friend.id,
            sealed: true,
            fs: true,
            payload: ForwardSecrecy.seal(from: world.friend.id, to: me.id, pairKey: key, clear: Envelope(kind: 'claude-dm-live', body: const {'s': 'Reading'}, ack: false).encode(), targets: [fs.bundle!]),
          );
      Future<void> comes() async {
        final n = heard.length;
        hub.take(typing(), from: world.friend.id);
        for (var i = 0; i < 1000 && heard.length == n; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        expect(heard, hasLength(n + 1));
      }

      int keys() => (jsonDecode(switch (app.choice(ForwardSecrecy.tailName, '')) { '' => '[]', final t => t }) as List).length;
      int names() => app.choice(SeenEnvelopes.tailName, '').length ~/ 16;
      await comes();
      expect([keys(), names()], [0, 0]);
      Net.instance.setAway(true);
      await pumpEventQueue();
      expect([keys(), names()], [1, 1]);
      await comes();
      expect([keys(), names()], [1, 1]);
      await Net.instance.shutdown();
      expect([keys(), names()], [2, 2]);
      // The routes that stopped write no more, whatever they still open: the next ones have the lists.
      expect(fs.open(from: world.friend.id, to: me.id, pairKey: key, payload: Packet.parse(typing())!.payload).result, FsResult.opened);
      fs.saveSoon();
      await fs.save();
      expect(board.seen!.take('late', DateTime.now().millisecondsSinceEpoch), Seen.fresh);
      await board.seen!.save();
      expect([keys(), names()], [2, 2]);
    });
  });
}
