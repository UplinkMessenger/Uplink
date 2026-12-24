// Times working out the keys shared with 100 friends, in Rust and in Dart: the first time, and again once kept.
// Run with flutter test --no-pub --reporter expanded tool/perf/peer_setup_bench.dart on a Mac or Windows.

// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/standalone/chats.dart';

void main() {
  test(
    'cold and warm peers for the same account',
    () async {
      final me = NetKeys.generate();
      final peers = List.generate(100, (i) {
        final p = NetKeys.generate();
        return Buddy(username: 'friend$i', id: p.id, key: base64Encode(p.public));
      });
      final expected = UsernameChats.peersOf(peers, me);
      final samples = List.generate(4, (_) => <int>[]);
      for (var i = 0; i < 12; i++) {
        final old = i.isEven;
        final chats = UsernameChats(save: () {}, buddies: () => peers)..debugDartPeerKeys = old;
        for (var warm = 0; warm < 2; warm++) {
          final watch = Stopwatch()..start();
          final got = await chats.peers(me);
          watch.stop();
          expect(got, equals(expected));
          if (i >= 2) samples[(old ? 0 : 1) + warm * 2].add(watch.elapsedMicroseconds);
        }
      }
      for (final group in samples) {
        group.sort();
      }
      debugPrint('100 peers, median us [cold Dart, cold Rust, warm Dart, warm Rust] ${[for (final group in samples) group[2]]}');
    },
    skip: !useNativeCompute,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
