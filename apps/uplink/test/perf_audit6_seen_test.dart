import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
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

  @override
  Future<void> write(String name, String value) {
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
        final big = [ForwardSecrecy.seenName, _World.dayName];
        _perf('seen1', 'characters given to the store for 200 messages, each a save of its own (5,000 one-off keys and 2,500 envelopes of the day held)', h.kept.bytes, 'characters');
        _perf('seen1', 'times one of the two whole lists was written for those 200 messages', big.fold(0, (n, name) => n + (h.kept.times[name] ?? 0)), 'writes');
        _perf('seen1', 'writes of any kind for those 200 messages', h.kept.written, 'writes');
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
        // Kept, all of them, two seconds after.
        late _Here next;
        unawaited(h.crashed().then((n) => next = n));
        async.flushMicrotasks();
        for (final o in offered) {
          expect(next.fs.targets(o.peer), hasLength(1));
        }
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
        // None is forgotten: every one of them is still known for a second copy by the run after this one.
        _pass(async, clock, const Duration(minutes: 6));
        late _Here next;
        unawaited(h.crashed().then((n) => next = n));
        async.flushMicrotasks();
        _perf('seen2', 'of those 100 beats, still known for a second copy after the app starts again', [for (final (e, _) in beats) if (next.seen.had('${world.me.id}:${e.id}')) e].length, 'envelopes');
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
      });
    });
  });
}
