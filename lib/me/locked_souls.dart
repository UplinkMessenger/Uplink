/// Stardust shown but not usable yet (services/relay/lib/stardust_locks.dart).
///
/// The relay says it with the count (`{"dir":"souls", "locked": {...}}`): how much, each part with why and what it
/// waits for, and the days the account and its number were first held, for the days left.
library;

import 'dart:convert';
import 'package:uplink_core/uplink_core.dart' as core;

class LockedSouls {
  const LockedSouls({required this.n, required this.parts, this.since, this.phoneSince, this.age = 30});

  final int n;
  final List<LockedPart> parts;

  /// The day the account's username was first held, and the day its number was verified (null: none yet).
  final DateTime? since, phoneSince;

  /// How many days old each must be.
  final int age;

  static LockedSouls? from(Object? j) => j is Map ? read(jsonEncode(j)) : null;

  static LockedSouls? read(String text) {
    final got = core.profileLockedGift(text);
    if (got == null) return null;
    DateTime? day(int? at) => at == null ? null : DateTime.fromMillisecondsSinceEpoch(at, isUtc: true);
    return LockedSouls(
      n: got.n,
      parts: [for (final p in got.parts) LockedPart(n: p.n, why: p.why, friend: p.friend)],
      since: day(got.since),
      phoneSince: day(got.phoneSince),
      age: got.age,
    );
  }

  String get _text => core.profileGiftRecord((
    n: n,
    parts: [for (final p in parts) (n: p.n, why: p.why, friend: p.friend)],
    since: since?.millisecondsSinceEpoch,
    phoneSince: phoneSince?.millisecondsSinceEpoch,
    age: age,
  ));
  Map<String, Object?> toJson() => jsonDecode(_text) as Map<String, Object?>;

  /// What waits for this account to be grown (the welcome gift), and what waits for friends.
  core.LockTotals get _totals => core.stardustLocked(_text);
  int get grownN => _totals.grown;
  int get friendsN => _totals.friends;

  /// Days until the account is [age] days old; 0 once it is, null where the relay hasn't said.
  int? accountDaysLeft(DateTime now) => since == null ? null : _left(since!, now);

  /// Days until the number is [age] days old; null with no number verified.
  int? phoneDaysLeft(DateTime now) => phoneSince == null ? null : _left(phoneSince!, now);

  int _left(DateTime from, DateTime now) => core.stardustDaysLeft(since: from.millisecondsSinceEpoch, now: now.millisecondsSinceEpoch, age: age);
}

class LockedPart {
  const LockedPart({required this.n, required this.why, this.friend});
  final int n;
  final String why;

  /// The friend's username it waits on (empty where they have none); null for the welcome gift.
  final String? friend;
}
