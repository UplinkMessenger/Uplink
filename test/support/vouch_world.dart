import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart' show expect, isTrue, pumpEventQueue;
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/me/me.dart' show MeError;
import 'package:ghost_relay/hub.dart';
import 'package:uplink_core/uplink_core.dart' show OwnHow;
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/packet.dart';
import 'package:uplink_routes/carrier.dart';

import 'package:ghost_messaging/stardust/stardust_v2.dart';
import 'package:uplink_crypto/signer.dart';

import 'stardust_relay.dart';
import 'hub_pair.dart';
import 'network.dart';
import 'still_clock.dart';

// For the vouches' tests (test/friends/vouches_test.dart, test/friends/vouches_screens_test.dart).

/// Installs that each hold their own key, on one relay, and reach each other sealed only where both hold the other as a friend.
/// The relay's directory says whose each username is.
class VouchWorld {
  VouchWorld([StillClock? clock]) : clock = clock ?? StillClock();
  final Map<String, VouchPort> byId = {}, byName = {};

  /// The clock they all go by.
  final StillClock clock;
  late final relay = MemoryHub(Hub(now: clock.now));

  /// Long enough for everyone to have told their friends who vouches for them.
  Future<void> carry() => clock.pass(const Duration(minutes: 4));
}

class VouchPort extends Device implements BuddiesPort, IntroductionPort {
  /// [core] is the one it is in, where that is not its own.
  VouchPort(this.world, this.name, {this.displayName = '', this.bio = '', super.keys, super.device, super.mine, super.pace, AppCore? core})
    : super(world.relay, core: core == null ? world.clock.core : () => core) {
    world
      ..byId[id] = this
      ..byName[name] = this;
    fate = (it) => cut.contains(it.to) ? Fate.lost : Fate.goes;
    use(relay);
  }

  final VouchWorld world;
  final String name;

  /// The list of its friends as it is kept, by which the keys are known that it seals with.
  String get list => _list;
  String _list = '[]';
  set list(String list) {
    _list = list;
    board?.know();
  }

  /// What it sent others, and what it told its account's other devices.
  Iterable<Went> get sent => went.where((it) => it.to != id);

  String get key => base64Encode(keys.public);

  @override
  String recall(String key) => choices[key] ?? '';
  @override
  void remember(String key, String value) => choices[key] = value;

  /// The relay that keeps its Stardust.
  final payments = StardustRelay();

  /// The core of its latest start.
  AppCore get seat => core;

  bool _opened = false;

  /// Its friends, not started yet; anew where it had them before.
  Buddies open() {
    if (_opened) restart();
    _opened = true;
    core.stardust = StardustV2(api: payments.api(KeysSigner(keys)));
    unawaited(hub.start());
    return Buddies(this, seat: core);
  }

  /// Its friends, started, on the relay.
  Future<Buddies> start() async {
    final it = open();
    await connect();
    await it.start();
    return it;
  }

  /// The installs nothing sent reaches, as someone who is away until it runs out.
  final cut = <String>{};

  @override
  Peer? byId(String id) => super.byId(id) ?? people.where((it) => it.id == id).firstOrNull;
  @override
  Iterable<Peer> get people => [
    for (final it in (jsonDecode(list) as List).cast<Map<String, dynamic>>())
      if (it['s'] != 'blocked') Peer(id: it['i'] as String, key: keyFor(base64Decode(it['k'] as String))),
  ];

  @override
  Future<Uint8List> sign(List<int> message) async => NetCrypto.sign(keys, message);

  /// Its key can't be read, as on a phone that is locked.
  bool locked = false;
  @override
  Future<({String id, String key})> me() async => locked ? throw Exception('locked') : (id: id, key: key);
  @override
  String? get username => name;
  @override
  String displayName, bio;

  /// The relay can't be asked who has a username; how often it was asked; and what each asking waits for, where a test
  /// holds them.
  bool directoryDown = false;
  int lookups = 0;
  Future<void> Function()? beforeWhois;

  @override
  Future<({String id, String key})?> whois(String username) async {
    lookups++;
    await beforeWhois?.call();
    if (directoryDown) throw MeError('The relay server can\'t be reached right now.');
    return switch (world.byName[username]) { final it? => (id: it.id, key: it.key), _ => null };
  }

  /// How often the list was kept; and what each keeping of it waits for, where a test holds one.
  int keeps = 0;
  Future<void> Function()? beforeKeep;

  @override
  Future<void> keep(String json) async {
    keeps++;
    await beforeKeep?.call();
    list = json;
  }

  @override
  Future<String> kept() async => list;

  /// Hands [to] an envelope as if this install sent it, whatever it would send itself (a replay, a forgery): under a name of
  /// its own, as one that was there before is not looked at again.
  void deliver(VouchPort to, Envelope e) => to.given(keys, Envelope(kind: e.kind, body: e.body, at: e.at, ack: e.ack));
}

/// One of the devices of an account that has several, in their own room on the relay.
class VouchDevice extends VouchPort {
  VouchDevice(super.world, super.name, {super.keys, super.device = 'phone'}) : super(mine: _key, pace: saysNothing);
  static final _key = NetCrypto.sha256(const [1]);

  /// The account has another device, and this one hears it in their room.
  Future<void> hears(String device) async {
    final other = Device(relay, keys: keys, core: world.clock.core, device: device, mine: _key, pace: saysNothing)..use(relay);
    await other.connect();
    await other.board!.sendToOwn(Envelope(kind: 'words', ack: false), key: _key, room: OwnHow.live);
    await world.clock.pass(Duration.zero);
    expect(own!.siblings, isTrue);
    await other.leave();
  }

  /// The room, which it comes into again, goes on handing it what it kept, until what is given back is called.
  Future<void Function()> handedMore() async {
    final late = <Object>[];
    onDial = (pair) => pair.dropToApp = (said) {
      if (said is! List<int>) return false;
      late.add(said);
      return true;
    };
    pair!.cut();
    await world.clock.pass(const Duration(seconds: 5));
    expect(own!.handingOver, isTrue);
    return () {
      onDial = null;
      pair!.dropToApp = null;
      late.forEach(pair!.answer);
    };
  }
}

Buddy friendOf(VouchPort p) => Buddy(username: p.name, id: p.keys.id, key: p.key, state: 'yes', at: 1);

/// Makes each pair in [pairs] friends, then starts every one.
Future<Map<VouchPort, Buddies>> makeFriends(List<(VouchPort, VouchPort)> pairs) async {
  final lists = <VouchPort, List<Buddy>>{};
  for (final (a, b) in pairs) {
    lists.putIfAbsent(a, () => []).add(friendOf(b));
    lists.putIfAbsent(b, () => []).add(friendOf(a));
  }
  final out = <VouchPort, Buddies>{};
  for (final e in lists.entries) {
    e.key.list = jsonEncode([for (final b in e.value) b.toJson()]);
    out[e.key] = await e.key.start();
  }
  return out;
}

/// The usernames of those who vouch for [of] (for this account, where it is null), as its card shows them once it is open.
Future<List<String>> vouchersOf(Buddies b, [Buddy? of]) async {
  b.vouchersOf(of);
  await pumpEventQueue();
  return [for (final v in b.vouchersOf(of)) v.username];
}

/// Until when [b] vouches for [of], the same way.
Future<DateTime?> vouchRunsOut(Buddies b, Buddy of) async {
  b.vouchRunsOut(of);
  await pumpEventQueue();
  return b.vouchRunsOut(of);
}
