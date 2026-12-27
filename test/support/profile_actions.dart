// A made-up friend list and profile for tests that add, accept or remove a friend.
// It notes each request, and can act as if offline or keep the answer waiting.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/net/net.dart' show Net;

import 'listed_friends.dart';

/// No call to the network, just the friend list and UI-facing responses.
class ProfileFriends extends Buddies {
  ProfileFriends() : super(ListedFriends(const [], null, ''));

  final calls = <String>[];
  bool offline = false;
  Completer<Buddy>? pending;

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

Future<MemoryMeStore> startProfile(ProfileFriends friends, {String name = 'robin', String? past, AppCore? core}) async {
  final store = MemoryMeStore()
    ..set('me_username', name)
    ..set('me_display', 'Robin')
    ..set('me_status', 'At home');
  if (past != null) store.set('me_picture_past', jsonEncode([past]));
  final routes = ChangeNotifier();
  addTearDown(routes.dispose);
  await Me.instance.start(store, routes, () => null, core: core);
  Buddies.instance = friends;
  addTearDown(() {
    Me.instance.asking = null;
    Buddies.instance = null;
  });
  return store;
}

/// A directory with this install's current name. It is read on greeting and before
/// giving up the old name. Only the actual changes go to the test's responder.
Future<void> greetProfile(Future<Map<String, dynamic>> Function(Map<String, Object?>) change, {bool ready = true, Me? profile}) async {
  final me = profile ?? Me.instance;
  me.seed(ready: ready);
  me.asking = (request) async {
    if (request['dir'] != 'name') return change(request);
    final name = me.username;
    return {'dir': 'name', if (name != null) 'k': Me.nameKeyOf(name), 'n': name};
  };
  await me.seat.running.settled;
  await me.relayGreeted(Net.defaultHub);
  await me.seat.running.settled;
}
