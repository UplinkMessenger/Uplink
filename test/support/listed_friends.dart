import 'dart:convert';

import 'package:ghost_messaging/friends/buddies.dart';

/// Somebody and the friends they have, with no network: for what shows friends, or asks who has a username ([directory]).
class ListedFriends implements BuddiesPort {
  ListedFriends([Iterable<Buddy> list = const [], this.username = 'matt', this.id = 'me']) : list = jsonEncode([for (final b in list) b.toJson()]);

  @override
  final String? username;
  final String id;

  /// The list as the phone keeps it, and how often it was kept.
  String list;
  int keeps = 0;

  /// Whose each username is, and which of them were asked for.
  final directory = <String, ({String id, String key})>{};
  final asked = <String>[];

  @override
  Future<({String id, String key})> me() async => (id: id, key: 'k');
  @override
  String get displayName => switch (username) { final it? => it[0].toUpperCase() + it.substring(1), _ => '' };
  @override
  String get bio => '';
  @override
  Future<({String id, String key})?> whois(String username) async {
    asked.add(username);
    return directory[username];
  }

  @override
  Future<void> keep(String json) async {
    keeps++;
    list = json;
  }

  @override
  Future<String> kept() async => list;
}
