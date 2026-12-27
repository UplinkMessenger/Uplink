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
import 'package:ghost_messaging/plugins/portable_sync.dart' show PortableTopic;
import 'package:ghost_messaging/standalone/chats.dart' show UsernameChats;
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

class _Device extends SharingDevice {
  _Device(super.relay, NetKeys me, Map<String, NetKeys> directory, FakeAsync async, {List<Buddy> friends = const []}) : port = _Port(me, directory), super(record: PortableTopic.connections, parts: (_) => const []) {
    port.list = jsonEncode([for (final b in friends) b.toJson()]);
    open();
    book = Buddies(port, seat: seat);
    unawaited(book.start());
    async.flushMicrotasks();
    port.sent.clear();
  }
  final _Port port;
  late final Buddies book;

  /// Where each stands here, by username.
  Map<String, String> get standing => {for (final b in book.all) b.username: b.state};
  Buddy friend(String name) => book.all.firstWhere((b) => b.username == name);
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
          final phone = _Device(record, me, people, async, friends: both), laptop = _Device(record, me, people, async, friends: both);
          passRecord(async, [phone, laptop]);
          body(async, record, phone, laptop);
          for (final d in [phone, laptop]) {
            d.book.dispose();
          }
        }, initialTime: DateTime(2026, 12, 25));

    test('one removed on the phone goes from the laptop, and no old copy brings them back', () => run((async, record, phone, laptop) {
          final old = [for (final b in laptop.book.all) b.toJson()];
          unawaited(phone.book.remove(phone.friend('ben')));
          passRecord(async, [phone, laptop]);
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
          unawaited(phone.book.block(phone.friend('ben').id));
          passRecord(async, [phone, laptop]);
          expect(laptop.standing, {'ben': 'blocked', 'cat': 'yes'});
          expect(laptop.port.sent, isEmpty);
          unawaited(phone.book.join(old));
          async.flushMicrotasks();
          expect(phone.standing, {'ben': 'blocked', 'cat': 'yes'});
          // Unblocked on the laptop: nobody on either, and no friend out of the account's kept copy.
          unawaited(laptop.book.unblock(laptop.friend('ben')));
          passRecord(async, [phone, laptop]);
          for (final d in [phone, laptop]) {
            unawaited(d.book.join(old));
            async.flushMicrotasks();
            expect(d.standing, {'cat': 'yes'});
          }
        }));

    test('made friends again after, they are friends on both', () => run((async, record, phone, laptop) {
          unawaited(phone.book.remove(phone.friend('ben')));
          passRecord(async, [phone, laptop]);
          unawaited(laptop.book.add('ben'));
          async.elapse(const Duration(seconds: 1));
          laptop.port.sealed.add((from: people['ben']!.id, envelope: Envelope(kind: 'buddy', body: {'s': 'yes', 'n': 'Ben'})));
          passRecord(async, [phone, laptop]);
          expect(phone.standing, {'cat': 'yes', 'ben': 'yes'});
          expect(laptop.standing, {'cat': 'yes', 'ben': 'yes'});
        }));

    test('a friend made on one is one on the other, by the key their id is made of', () => run((async, record, phone, laptop) {
          unawaited(phone.book.add('dan'));
          async.elapse(const Duration(seconds: 1));
          phone.port.sealed.add((from: people['dan']!.id, envelope: Envelope(kind: 'buddy', body: {'s': 'yes', 'n': 'Dan'})));
          passRecord(async, [phone, laptop]);
          expect(laptop.standing['dan'], 'yes');
          expect(laptop.friend('dan').key, base64Encode(people['dan']!.public));
          // A line whose key is another's is nobody.
          final held = record.of(PortableTopic.connections);
          (held['items'] as Map)['own:friends:${'e' * 32}'] = {'n': 5, 'd': 'x', 'value': {'at': 5000, 'u': 'eve', 'k': base64Encode(people['cat']!.public)}};
          record.keep(PortableTopic.connections, held);
          passRecord(async, [phone, laptop]);
          expect(laptop.standing.keys, isNot(contains('eve')));
        }));

    test('one who ended it themselves is gone from both, though one device heard', () => run((async, record, phone, laptop) {
          phone.port.sealed.add((from: people['cat']!.id, envelope: Envelope(kind: 'buddy', body: {'s': 'end'})));
          passRecord(async, [phone, laptop]);
          expect(laptop.standing, {'ben': 'yes'});
        }));

    test('blocked here and written to there while apart: the block stands on both', () => run((async, record, phone, laptop) {
          record.up = false;
          unawaited(phone.book.block(phone.friend('ben').id));
          laptop.port.sealed.add((from: people['ben']!.id, envelope: Envelope(kind: 'buddy', body: {'s': 'me', 'n': 'Benjamin'})));
          passRecord(async, [phone, laptop]);
          expect(laptop.friend('ben').name, 'Benjamin');
          record.up = true;
          passRecord(async, [phone, laptop]);
          expect(phone.standing['ben'], 'blocked');
          expect(laptop.standing['ben'], 'blocked');
        }));

    test('an account of three hundred friends still fits', () => fakeAsync((async) {
          final record = FakeRecord();
          final many = {for (var i = 0; i < 300; i++) 'someone-$i': NetKeys.generate()};
          final phone = _Device(record, me, many, async, friends: [for (final e in many.entries) Buddy(username: e.key, id: e.value.id, key: base64Encode(e.value.public), at: 1000)]);
          final laptop = _Device(record, me, many, async);
          passRecord(async, [phone, laptop]);
          expect(laptop.standing, hasLength(300));
        }));
  });

  group('circles and spaces', () {
    // One of each in a process, so the other device is what it wrote: lines as they stand in the record.
    final app = AppState()..keep('acct_address', 'me'), relay = FakeRecord();
    late SharedChoices shared;
    Circle circle(String digit, String name) => Circle.fromLink('c.${digit * 64}.${base64Url.encode(utf8.encode(name)).replaceAll('=', '')}')!;
    setUpAll(() async {
      final seat = RecordSeat(relay, app);
      UsernameChats.app = UsernameChats(buddies: () => const [], seat: seat);
      await Circles.instance.start(app);
      await Voice.instance.start(app);
      shared = SharedChoices(app, {PortableTopic.connections: sharedPeople()}, seat: seat)..start();
    });
    tearDownAll(() => UsernameChats.app = null);

    /// What this device has the account say of each circle or space, by its key.
    Future<Map<String, Object?>> said(String part) async {
      expect(await shared.sync(), isNull);
      final items = relay.of(PortableTopic.connections)['items'] as Map? ?? const {};
      return {
        for (final MapEntry(:String key, :value) in items.cast<String, Map>().entries)
          if (key.startsWith('own:$part:')) key.substring('own:$part:'.length): value['value'],
      };
    }

    /// Another device has each of [lines] say so now.
    Future<void> other(String part, Map<String, Object?> lines) async {
      final whole = relay.of(PortableTopic.connections), items = (whole['items'] ??= <String, Object?>{}) as Map;
      for (final MapEntry(:key, :value) in lines.entries) {
        final was = items['own:$part:$key'] as Map?;
        items['own:$part:$key'] = {'n': (was?['n'] as int? ?? 0) + 1, 'd': 'z', 'at': DateTime.now().millisecondsSinceEpoch, 'value': value};
      }
      relay.keep(PortableTopic.connections, {'v': 1, ...whole});
      expect(await shared.sync(), isNull);
      await Circles.instance.settled;
      await pumpEventQueue();
    }

    test('a circle joined elsewhere is held here by its name and key', () async {
      await Circles.instance.join(circle('a', 'Alpha'));
      expect(((await said('circles'))['a' * 64]! as Map)['at'], greaterThan(0));
      await other('circles', {'b' * 64: {'at': 9000, 'l': '${'b' * 64}.QmV0YQ'}});
      expect({for (final c in Circles.instance.all) c.name}, {'Alpha', 'Beta'});
      expect(Circles.instance.joinedAt('b' * 64), 9000, reason: 'a kick from before the other device came back is none');
    });

    test('one left elsewhere is left here, unless it was joined again since', () async {
      final c = await Circles.instance.join(circle('c', 'Gamma'));
      final at = Circles.instance.joinedAt(c.seed);
      await other('circles', {c.seed: {'gone': at - 1}});
      expect(Circles.instance.bySeed(c.seed), isNotNull, reason: 'left before it was joined here');
      await other('circles', {c.seed: {'gone': at + 1}});
      expect(Circles.instance.bySeed(c.seed), isNull);
      // The account's kept copy still has it.
      expect(await Circles.instance.fromAccount([c.toJson()]), 0);
      expect((await said('circles'))[c.seed], {'gone': at + 1}, reason: 'and this device says so too');
      // Joined again on the other: back here, for all that it was left here once.
      await other('circles', {c.seed: {'at': at + 2, 'l': '${c.seed}.QWxwaGE'}});
      expect(Circles.instance.bySeed(c.seed)?.name, 'Alpha');
    });

    test('one left here is said, and one this device was put out of is not', () async {
      final me = KeysSigner(NetKeys.generate()), owner = KeysSigner(NetKeys.generate()), key = NetCrypto.hex(owner.publicKey);
      Circles.instance.signerOverride = me;
      addTearDown(() => Circles.instance.signerOverride = null);
      Future<CircleManifest> beta(int version, Map<String, Object?> extra) =>
          CircleManifest(owner: key, version: version, name: 'Beta', extra: extra).signedBy(owner.id, owner.publicKey, owner.sign);
      final a = await Circles.instance.join(circle('d', 'Delta'));
      final b = await Circles.instance.join(Circle(seed: 'e' * 64, owner: key, manifest: await beta(1, const {})));
      final joined = Circles.instance.joinedAt(a.seed);
      await Circles.instance.leave(a);
      expect((await said('circles'))[a.seed], {'gone': greaterThanOrEqualTo(joined)});
      final out = await beta(2, {'rm': [me.id]});
      await Circles.instance.heard(b, owner.id, {'t': 'circle', 'm': out.toJson()});
      expect(Circles.instance.bySeed(b.seed), isNull);
      expect((await said('circles'))[b.seed], isNot(contains('gone')));
    });

    test('a space made elsewhere is here, and one removed goes', () async {
      final c = await Voice.instance.make('Porch');
      expect(await said('spaces_own'), contains(c.seed));
      await other('spaces_own', {'c' * 64: {'at': 50, 'c': VoiceChannel(seed: 'c' * 64, name: 'Garden').toJson()}});
      expect({for (final o in Voice.instance.own) o.name}, containsAll(['Porch', 'Garden']));
      await other('spaces_own', {c.seed: {'gone': Voice.instance.cameAt(c.seed) + 1}, 'c' * 64: {'gone': 40}});
      expect({for (final o in Voice.instance.own) o.name}, {'Garden'}, reason: 'one was removed after it was made, the other before it came back');
      expect(Voice.instance.removed(c.seed), isTrue);
      await Voice.instance.forget(Voice.instance.own.single);
      expect((await said('spaces_own'))['c' * 64], contains('gone'));
    });
  });
}
