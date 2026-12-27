import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart' show pumpEventQueue;
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/stardust/stardust_v2.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/packet.dart';
import 'package:uplink_crypto/signer.dart';

import 'stardust_relay.dart';
import 'still_clock.dart';

// For the vouches' tests (test/friends/vouches_test.dart, test/friends/vouches_screens_test.dart).

/// Installs that each hold their own key, reach each other sealed only where both hold the other as a friend, and
/// write down everything sent.
class VouchWorld {
  final Map<String, VouchPort> byId = {};

  /// The clock they all go by.
  final clock = StillClock();

  /// Long enough for everyone to have told their friends who vouches for them.
  Future<void> carry() => clock.pass(const Duration(minutes: 4));
}

class VouchPort implements BuddiesPort, IntroductionPort {
  VouchPort(this.world, this.name, {NetKeys? keys}) : keys = keys ?? NetKeys.generate() {
    world.byId[this.keys.id] = this;
  }

  final VouchWorld world;
  final String name;
  final NetKeys keys;
  String list = '[]';
  final sent = <({String to, Envelope envelope, bool sealed})>[];
  final _in = StreamController<({String from, Envelope envelope})>.broadcast();
  final _hellos = StreamController<({String from, Envelope envelope})>.broadcast();

  String get key => base64Encode(keys.public);

  /// What it keeps beside its friends, from one start to the next.
  final choices = <String, String>{};
  @override
  String recall(String key) => choices[key] ?? '';
  @override
  void remember(String key, String value) => choices[key] = value;

  /// The relay that keeps its Stardust.
  final relay = StardustRelay();

  /// The core of its latest start.
  late AppCore seat;

  /// Its friends, not started yet.
  Buddies open() => Buddies(this, seat: seat = world.clock.core()..stardust = StardustV2(api: relay.api(KeysSigner(keys))));

  /// The installs nothing sent reaches.
  final cut = <String>{};
  bool _holds(String id) => (jsonDecode(list) as List).any((b) => (b as Map)['i'] == id && b['s'] != 'blocked');

  @override
  Future<Uint8List> sign(List<int> message) async => NetCrypto.sign(keys, message);
  /// Its key can't be read, as on a phone that is locked.
  bool locked = false;
  @override
  Future<({String id, String key})> me() async => locked ? throw Exception('locked') : (id: keys.id, key: key);
  @override
  String? get username => name;
  @override
  String get displayName => '';
  @override
  String get bio => '';
  @override
  Future<({String id, String key})?> whois(String username) async => null;
  @override
  Future<void> keep(String json) async => list = json;
  @override
  Future<String> kept() async => list;

  @override
  Future<bool> send(String id, Envelope envelope, {bool sealed = true}) async {
    sent.add((to: id, envelope: envelope, sealed: sealed));
    // Lost on the way to those [cut] names, as to someone who is away until it runs out.
    if (cut.contains(id)) return true;
    final to = world.byId[id];
    if (to == null || (sealed && (!_holds(id) || !to._holds(keys.id)))) return false;
    scheduleMicrotask(() => (sealed ? to._in : to._hellos).add((from: keys.id, envelope: envelope)));
    return true;
  }

  /// Hands [to] an envelope as if this install sent it, whatever it would send itself (a replay, a forgery).
  void deliver(VouchPort to, Envelope e) => scheduleMicrotask(() => to._in.add((from: keys.id, envelope: e)));

  @override
  Stream<({String from, Envelope envelope})> get received => _in.stream;
  @override
  Stream<({String from, Envelope envelope})> get greetings => _hellos.stream;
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
    out[e.key] = e.key.open();
    await out[e.key]!.start();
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
