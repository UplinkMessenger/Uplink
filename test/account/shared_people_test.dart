// Who and what a person is with, the same on every device of the account (lib/account/shared_parts.dart): a friend
// removed or blocked, a circle left, a space removed stay so, and one come back to is back.
import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/shared_choices.dart';
import 'package:ghost_messaging/account/shared_parts.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/packet.dart';

import '../support/circle_records.dart';
import '../support/shared_record.dart';

/// One device's side of the account: its own list, and what it sent to whom.
class _Port implements BuddiesPort {
  _Port(this.keys, this.directory);
  final NetKeys keys;
  final Map<String, NetKeys> directory;
  final sent = <String>[];
  final sealed = StreamController<({String from, Envelope envelope})>.broadcast(sync: true);
  final hellos = StreamController<({String from, Envelope envelope})>.broadcast(sync: true);
  String list = '[]';

  @override
  Future<({String id, String key})> me() async => (id: keys.id, key: base64Encode(keys.public));
  @override
  String? get username => 'matt';
  @override
  String get displayName => 'Matt';
  @override
  String get bio => '';
  @override
  Future<({String id, String key})?> whois(String username) async {
    final k = directory[username];
    return k == null ? null : (id: k.id, key: base64Encode(k.public));
  }

  @override
  Future<void> keep(String json) async => list = json;
  @override
  Future<String> kept() async => list;
  @override
  Future<bool> send(String id, Envelope envelope, {bool sealed = true}) async {
    sent.add('${envelope.body['s'] ?? envelope.body['buddy']} ${directory.entries.where((e) => e.value.id == id).firstOrNull?.key}');
    return true;
  }

  @override
  Stream<({String from, Envelope envelope})> get received => sealed.stream;
  @override
  Stream<({String from, Envelope envelope})> get greetings => hellos.stream;
}

class _Device {
  _Device(FakeRecord record, String name, NetKeys me, Map<String, NetKeys> directory, FakeAsync async, {List<Buddy> friends = const []}) : port = _Port(me, directory) {
    port.list = jsonEncode([for (final b in friends) b.toJson()]);
    app.keep('acct_address', 'me');
    book = Buddies(port);
    unawaited(book.start());
    async.flushMicrotasks();
    port.sent.clear();
    shared = SharedChoices(app, [FriendsPart(book)], port: FakeRecordPort(record), device: name)..start();
    book.addListener(shared.touched);
  }
  final app = AppState();
  final _Port port;
  late final Buddies book;
  late final SharedChoices shared;

  /// Where each stands here, by username.
  Map<String, String> get standing => {for (final b in book.all) b.username: b.state};
  Buddy of(String name) => book.all.firstWhere((b) => b.username == name);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null));

  group('friends', () {
    final me = NetKeys.generate(), people = {for (final n in ['ben', 'cat', 'dan']) n: NetKeys.generate()};
    Buddy friend(String name, {int at = 1000, String state = 'yes', String said = ''}) => Buddy(username: name, id: people[name]!.id, key: base64Encode(people[name]!.public), state: state, at: at, name: said);

    void run(void Function(FakeAsync async, FakeRecord record, _Device phone, _Device laptop) body) => fakeAsync((async) {
          final record = FakeRecord();
          final both = [friend('ben'), friend('cat')];
          final phone = _Device(record, 'p', me, people, async, friends: both), laptop = _Device(record, 'l', me, people, async, friends: both);
          passRecord(async, [phone.shared, laptop.shared]);
          body(async, record, phone, laptop);
          for (final d in [phone, laptop]) {
            d.shared.dispose();
            d.book.dispose();
          }
        }, initialTime: DateTime(2026, 12, 25));

    test('one removed on the phone goes from the laptop, and no old copy brings them back', () => run((async, record, phone, laptop) {
          final old = [for (final b in laptop.book.all) b.toJson()];
          unawaited(phone.book.remove(phone.of('ben')));
          passRecord(async, [phone.shared, laptop.shared]);
          expect(laptop.standing, {'cat': 'yes'});
          expect(laptop.port.sent, isEmpty, reason: 'the phone told them; once is enough');
          // The account's kept copy, sealed before it.
          for (final d in [phone, laptop]) {
            unawaited(d.book.join(jsonEncode(old)));
            async.flushMicrotasks();
            expect(d.standing, {'cat': 'yes'});
          }
        }));

    test('one blocked on the phone is blocked on the laptop, and not by an old copy a friend again', () => run((async, record, phone, laptop) {
          final old = jsonEncode([for (final b in laptop.book.all) b.toJson()]);
          unawaited(phone.book.block(phone.of('ben').id));
          passRecord(async, [phone.shared, laptop.shared]);
          expect(laptop.standing, {'ben': 'blocked', 'cat': 'yes'});
          expect(laptop.port.sent, isEmpty);
          unawaited(phone.book.join(old));
          async.flushMicrotasks();
          expect(phone.standing, {'ben': 'blocked', 'cat': 'yes'});
          // Unblocked on the laptop: nobody on either, and no friend out of the account's kept copy.
          unawaited(laptop.book.unblock(laptop.of('ben')));
          passRecord(async, [phone.shared, laptop.shared]);
          for (final d in [phone, laptop]) {
            unawaited(d.book.join(old));
            async.flushMicrotasks();
            expect(d.standing, {'cat': 'yes'});
          }
        }));

    test('made friends again after, they are friends on both', () => run((async, record, phone, laptop) {
          unawaited(phone.book.remove(phone.of('ben')));
          passRecord(async, [phone.shared, laptop.shared]);
          unawaited(laptop.book.add('ben'));
          async.elapse(const Duration(seconds: 1));
          laptop.port.sealed.add((from: people['ben']!.id, envelope: Envelope(kind: 'buddy', body: {'s': 'yes', 'n': 'Ben'})));
          passRecord(async, [phone.shared, laptop.shared]);
          expect(phone.standing, {'cat': 'yes', 'ben': 'yes'});
          expect(laptop.standing, {'cat': 'yes', 'ben': 'yes'});
        }));

    test('a friend made on one is one on the other, by the key their id is made of', () => run((async, record, phone, laptop) {
          unawaited(phone.book.add('dan'));
          async.elapse(const Duration(seconds: 1));
          phone.port.sealed.add((from: people['dan']!.id, envelope: Envelope(kind: 'buddy', body: {'s': 'yes', 'n': 'Dan'})));
          passRecord(async, [phone.shared, laptop.shared]);
          expect(laptop.standing['dan'], 'yes');
          expect(laptop.of('dan').key, base64Encode(people['dan']!.public));
          // A line whose key is another's is nobody.
          final items = record.value['items'] as Map;
          items['own:friends:${'e' * 32}'] = {'n': 5, 'd': 'x', 'value': {'at': 5000, 'u': 'eve', 'k': base64Encode(people['cat']!.public)}};
          record.revision++;
          passRecord(async, [phone.shared, laptop.shared]);
          expect(laptop.standing.keys, isNot(contains('eve')));
        }));

    test('one who ended it themselves is gone from both, though one device heard', () => run((async, record, phone, laptop) {
          phone.port.sealed.add((from: people['cat']!.id, envelope: Envelope(kind: 'buddy', body: {'s': 'end'})));
          passRecord(async, [phone.shared, laptop.shared]);
          expect(laptop.standing, {'ben': 'yes'});
        }));

    test('blocked here and written to there while apart: the block stands on both', () => run((async, record, phone, laptop) {
          record.up = false;
          unawaited(phone.book.block(phone.of('ben').id));
          laptop.port.sealed.add((from: people['ben']!.id, envelope: Envelope(kind: 'buddy', body: {'s': 'me', 'n': 'Benjamin'})));
          passRecord(async, [phone.shared, laptop.shared]);
          expect(laptop.of('ben').name, 'Benjamin');
          record.up = true;
          passRecord(async, [phone.shared, laptop.shared]);
          expect(phone.standing['ben'], 'blocked');
          expect(laptop.standing['ben'], 'blocked');
        }));

    test('an account of three hundred friends still fits', () => fakeAsync((async) {
          final record = FakeRecord();
          final many = {for (var i = 0; i < 300; i++) 'someone-$i': NetKeys.generate()};
          final phone = _Device(record, 'p', me, many, async, friends: [for (final e in many.entries) Buddy(username: e.key, id: e.value.id, key: base64Encode(e.value.public), at: 1000)]);
          final laptop = _Device(record, 'l', me, many, async);
          passRecord(async, [phone.shared, laptop.shared]);
          expect(phone.shared.problem, isNull);
          expect(laptop.standing, hasLength(300));
        }));
  });

  group('circles and spaces', () {
    // One of each in a process, so the other device is what it wrote: lines as they stand in the record.
    final app = AppState();
    late CirclesPart circles;
    late SpacesPart spaces;
    Circle circle(String digit, String name) => Circle.fromLink('c.${digit * 64}.${base64Url.encode(utf8.encode(name)).replaceAll('=', '')}')!;
    setUpAll(() async {
      await Circles.instance.start(app);
      await Voice.instance.start(app);
    });
    setUp(() async {
      await Circles.instance.clear();
      circles = CirclesPart(Circles.instance);
      spaces = SpacesPart(Voice.instance);
    });

    Future<void> apply(Map<String, Object?> lines) {
      circles.apply(lines);
      return Circles.instance.settled;
    }

    test('a circle joined elsewhere is held here by its name and key', () async {
      await Circles.instance.join(circle('a', 'Alpha'));
      final lines = jsonDecode(jsonEncode(circles.read())) as Map<String, dynamic>;
      expect((lines['a' * 64] as Map)['at'], greaterThan(0));
      final other = {'b' * 64: {'at': 9000, 'l': '${'b' * 64}.QmV0YQ'}};
      await apply({...lines, ...other});
      expect({for (final c in Circles.instance.all) c.name}, {'Alpha', 'Beta'});
      expect(Circles.instance.joinedAt('b' * 64), 9000, reason: 'a kick from before the other device came back is none');
    });

    test('one left elsewhere is left here, unless it was joined again since', () async {
      final c = await Circles.instance.join(circle('a', 'Alpha'));
      final at = Circles.instance.joinedAt(c.seed);
      await apply({c.seed: {'gone': at - 1}});
      expect(Circles.instance.all, hasLength(1), reason: 'left before it was joined here');
      await apply({c.seed: {'gone': at + 1}});
      expect(Circles.instance.all, isEmpty);
      // The account's kept copy still has it.
      expect(await Circles.instance.fromAccount([c.toJson()]), 0);
      expect(circles.read(), {c.seed: {'gone': at + 1}}, reason: 'and this device says so too');
      // Joined again on the other: back here, for all that it was left here once.
      await apply({c.seed: {'at': at + 2, 'l': '${c.seed}.QWxwaGE'}});
      expect(Circles.instance.all.single.name, 'Alpha');
    });

    test('one left here is said, and one this device was put out of is not', () async {
      final me = KeysSigner(NetKeys.generate()), owner = KeysSigner(NetKeys.generate()), key = NetCrypto.hex(owner.publicKey);
      Circles.instance.signerOverride = me;
      addTearDown(() => Circles.instance.signerOverride = null);
      Future<CircleManifest> beta(int version, Map<String, Object?> extra) =>
          CircleManifest(owner: key, version: version, name: 'Beta', extra: extra).signedBy(owner.id, owner.publicKey, owner.sign);
      final a = await Circles.instance.join(circle('a', 'Alpha'));
      final b = await Circles.instance.join(Circle(seed: 'b' * 64, owner: key, manifest: await beta(1, const {})));
      await Circles.instance.leave(a);
      expect(SharedStanding.standing(circles.read()[a.seed])!.gone, isTrue);
      expect(circles.newer(a.seed, circles.read()[a.seed], {'at': Circles.instance.joinedAt(a.seed)}), greaterThan(0));
      final out = await beta(2, {'rm': [me.id]});
      await Circles.instance.heard(b, owner.id, {'t': 'circle', 'm': out.toJson()});
      expect(Circles.instance.bySeed(b.seed), isNull);
      expect(circles.read(), isNot(contains(b.seed)));
    });

    test('a space made elsewhere is here, and one removed goes', () async {
      final c = await Voice.instance.make('Porch');
      final mine = jsonDecode(jsonEncode(spaces.read())) as Map<String, dynamic>;
      spaces.apply({...mine, 'c' * 64: {'at': 50, 'c': VoiceChannel(seed: 'c' * 64, name: 'Garden').toJson()}});
      await pumpEventQueue();
      expect({for (final o in Voice.instance.own) o.name}, containsAll(['Porch', 'Garden']));
      spaces.apply({c.seed: {'gone': Voice.instance.cameAt(c.seed) + 1}, 'c' * 64: {'gone': 40}});
      await pumpEventQueue();
      expect({for (final o in Voice.instance.own) o.name}, {'Garden'}, reason: 'one was removed after it was made, the other before it came back');
      expect(Voice.instance.removed(c.seed), isTrue);
      await Voice.instance.forget(Voice.instance.own.single);
      expect(SharedStanding.standing(spaces.read()['c' * 64])!.gone, isTrue);
    });
  });
}
