// The keys this device has with each friend (UsernameChats.peers). Blocked friends and bad keys are left out.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/standalone/chats.dart';

import '../support/peers_of.dart';

Buddy peer(NetKeys p, String name, {String state = 'yes'}) => Buddy(username: name, id: p.id, key: base64Encode(p.public), state: state);

void main() {
  test('cached and new routes preserve order, address eligibility and account boundaries', () async {
    final me = NetKeys.generate(), other = NetKeys.generate();
    final friend = peer(NetKeys.generate(), 'friend');
    var friends = [
      friend,
      peer(NetKeys.generate(), 'blocked', state: 'blocked'),
      peer(NetKeys.generate(), 'asked', state: 'asked'),
      Buddy(username: 'bad', id: friend.id, key: 'bad-!?'),
      Buddy(username: 'mismatch', id: other.id, key: friend.key),
      friend,
    ];
    final chats = UsernameChats(save: () {}, buddies: () => friends);
    final ref = peersOf(friends, me);
    final first = await chats.peers(me);
    expect(first, equals(ref));
    (first.first['key'] as Uint8List).fillRange(0, 32, 0);
    expect(await chats.peers(me), equals(ref));
    friends = [friends[2], friend, peer(NetKeys.generate(), 'new', state: 'invited')];
    expect(await chats.peers(me), equals(peersOf(friends, me)));
    expect(await chats.peers(other), equals(peersOf(friends, other)));
    chats.forgetPeers();
    expect(await chats.peers(me), equals(peersOf(friends, me)));
  });
}
