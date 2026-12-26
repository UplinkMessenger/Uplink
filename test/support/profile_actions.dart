// A made-up friend list and profile for tests that add, accept or remove a friend.
// It notes each request, and can act as if offline or keep the answer waiting.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/me/me.dart';

class _Port extends Fake implements BuddiesPort {
  @override
  Future<({String id, String key})> me() async => (id: '', key: '');
  @override
  String? get username => null;
  @override
  String get displayName => '';
  @override
  String get bio => '';
  @override
  Future<String> kept() async => '[]';
  @override
  Future<void> keep(String json) async {}
}

/// No call to the network, just the friend list and UI-facing responses.
class ProfileFriends extends Buddies {
  ProfileFriends() : super(_Port());

  int shares = 0;
  final calls = <String>[];
  bool offline = false;
  Completer<Buddy>? pending;

  @override
  Future<void> shareProfile() async => shares++;

  @override
  Future<Buddy> add(String username, {String? keyPrefix, String? pay}) async {
    calls.add('ask $username');
    if (offline) throw MeError('Friend requests unavailable');
    if (pending != null) return pending!.future;
    final buddy = Buddy(username: username, id: '04' * 16, key: '', state: 'asked');
    all = [...all, buddy];
    notifyListeners();
    return buddy;
  }

  @override
  Future<void> remove(Buddy buddy) async {
    calls.add('remove ${buddy.username}');
    all = [...all]..remove(buddy);
    notifyListeners();
  }

  @override
  Future<void> decline(Buddy buddy) async {
    calls.add('decline ${buddy.username}');
    all = [...all]..remove(buddy);
    notifyListeners();
  }

  @override
  Future<Buddy> accept(Buddy buddy) async {
    calls.add('accept ${buddy.username}');
    final accepted = buddy.copyWith(state: 'yes');
    all = [for (final friend in all) friend == buddy ? accepted : friend];
    notifyListeners();
    return accepted;
  }
}

Future<MemoryMeStore> startProfile(ProfileFriends friends, {String name = 'robin'}) async {
  final store = MemoryMeStore()
    ..set('me_username', name)
    ..set('me_display', 'Robin')
    ..set('me_status', 'At home');
  final routes = ChangeNotifier();
  addTearDown(routes.dispose);
  await Me.instance.start(store, routes, () => null);
  Buddies.instance = friends;
  addTearDown(() {
    Me.instance.asking = null;
    Buddies.instance = null;
  });
  return store;
}
