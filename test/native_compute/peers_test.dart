// The keys shared with each friend (lib/standalone/chats.dart), set up in Rust as in Dart. Blocked friends and invalid
// keys are left out.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/standalone/chats.dart';

Buddy peer(NetKeys p, String name, {String state = 'yes'}) => Buddy(username: name, id: p.id, key: base64Encode(p.public), state: state);
void main() {
  test('native and existing peer setup agree in both directions and skip invalid records', () {
    final alice = NetKeys.generate(), bob = NetKeys.generate();
    final keys = nativePeerKeys(alice.scalar, [bob.public, Uint8List(33), alice.public]);
    if (!useNativeCompute) {
      expect(keys, isNull);
      return;
    }
    final shared = NetCrypto.netKey(NetCrypto.conversationKey(alice, bob.public)!);
    expect(keys![0], orderedEquals(shared));
    expect(keys[1], isNull);
    expect(keys[2], orderedEquals(NetCrypto.netKey(NetCrypto.conversationKey(alice, alice.public)!)));
    expect(nativePeerKeys(bob.scalar, [alice.public])!.single, orderedEquals(shared));
    expect(nativePeerKeys(alice.scalar, List.filled(513, bob.public)), isNull);
  });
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
    final ref = UsernameChats.peersOf(friends, me);
    final first = await chats.peers(me);
    expect(first, equals(ref));
    (first.first['key'] as Uint8List).fillRange(0, 32, 0);
    expect(await chats.peers(me), equals(ref));
    friends = [friends[2], friend, peer(NetKeys.generate(), 'new', state: 'invited')];
    expect(await chats.peers(me), equals(UsernameChats.peersOf(friends, me)));
    expect(await chats.peers(other), equals(UsernameChats.peersOf(friends, other)));
    chats.forgetPeers();
    expect(await chats.peers(me), equals(UsernameChats.peersOf(friends, me)));
  });
}
