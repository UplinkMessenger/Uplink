import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:uplink_core/uplink_core.dart' as core;

/// A circle relay's limits (docs/network/circle-relays.md, "Contracts between the stages", Limits): what its host chose in
/// Settings › Host Relay's wizard, kept as `limits.json` in the relay's folder, which the relay reads as it starts
/// (services/relay/lib/host_limits.dart reads the same JSON; test/relay_host/relay_host_limits_test.dart holds the two to it). Pure, so the
/// screens draw it in any build: the file itself is read and written by lib/relay_host/relay_host_io.dart
/// ([relayLimitsFile]), the one file that may name the relay.
///
/// `{"v":1,"disk":…,"up":…|0,"down":…|0,"month":…|0,"resetDay":1-28,"wifiOnly":bool,"drive":"<path>","directWhenDown":bool,"public":bool,"shares":{"public":w,"<roomHash>":w,…}}`: sizes in
/// bytes, rates in bytes a second, 0 meaning no cap.
@immutable
class HostLimits {
  const HostLimits({required this.disk, this.up = 0, this.down = 0, this.month = 0, this.resetDay = 1, this.wifiOnly = false, this.drive = '', this.directWhenDown = false, this.public = false, this.shares = const {}, this.storagePay = false});

  static const version = 1;

  /// The least disk a relay may be given: 1 GB, as the app shows sizes.
  static final leastDisk = _rules.leastDisk;
  static final _rules = core.hostingRelayRules();

  /// One budget shared by every selected circle. These are also choices in the limits editor.
  static final quick = _quickLimits();
  static HostLimits _quickLimits() {
    final limits = HostLimits.fromRecord(core.hostingQuick(false));
    return limits.copyWith(shares: Map.unmodifiable(limits.shares));
  }

  /// File names in the relay's folder: the limits, and the month's count beside them.
  static const fileName = 'limits.json', usageFileName = 'usage.json';

  /// What the relay may keep on disk, in all.
  final int disk;

  /// Upload (out of this device) and download (into it), in bytes a second; 0 for no cap.
  final int up, down;

  /// What may pass in a month, both ways together; 0 for no cap.
  final int month;

  /// The day of the month the month's count starts again, 1 to 28.
  final int resetDay;

  /// Only on Wi-Fi or Ethernet, never a phone's mobile data (always, on Android).
  final bool wifiOnly;

  /// The folder on the chosen drive where history and Files are kept; empty for the relay's own folder.
  final String drive;

  /// Whether the host lets its circles reach this device directly, seeing its IP address, while Uplink's relays are
  /// down (docs/network/circle-relays.md, `direct`); off unless chosen. Offers carry the device's Direct node id only when on.
  final bool directWhenDown;

  /// Whether the host is paid Stardust for the storage the relay gives its circles (docs/payments/circle-storage-pay.md): the
  /// app then signs a keeper card naming them for the relay, which shows it to Uplink's relays, so they know the relay
  /// is theirs. Off unless chosen.
  final bool storagePay;

  /// Whether the host shares the relay with everyone on Uplink besides its circles (docs/network/circle-relays.md, section 8,
  /// stage 7); off unless chosen.
  final bool public;

  /// How [disk] is divided (docs/network/circle-relays.md, section 9): a weight for "Everyone on Uplink" ([publicShare]) and for
  /// each circle that accepted it, by its room hash; one missing counts 1, so evenly by default. Each share is a
  /// ceiling for what its circle (or the public) keeps, lent to the others while it isn't used.
  final Map<String, int> shares;

  /// The key of the public's share.
  static const publicShare = 'public';

  static final _missingWeight = core.hostingDefaults().missingWeight;

  /// The weight of [key]'s share.
  int weightOf(String key) => shares[key] ?? _missingWeight;

  /// What each of [keys] (the public, where shared, and each circle that accepted it) may keep: [disk] divided by
  /// their weights, whatever is left over by rounding going to the first.
  Map<String, int> shareBytes(Iterable<String> keys) {
    final all = keys.toList();
    final shares = core.hostingAllocation(disk: disk, shares: record.shares, keys: all);
    return {for (final (i, key) in all.indexed) key: shares[i]};
  }

  static Map<String, int> sharesOf(Object? j) {
    if (j is! Map) return const {};
    // Drop only things the JSON codec cannot carry. The core validates the weights.
    final text = jsonEncode(_encodable(j));
    return {for (final item in core.hostingWeights(text)) item.room: item.weight};
  }

  /// Its split of [disk]: history 20% and held DMs 10%, at most [historyMost] and [heldMost], and Files the rest, as
  /// the relay splits it (services/relay/lib/host_limits.dart).
  core.HostingBudget get _budget => core.hostingBudget(disk, const []);
  int get historyBytes => _budget.history;
  int get heldBytes => _budget.held;
  int get filesBytes => _budget.files;

  /// The most kept for history and for held DMs, however big the disk.
  static final historyMost = _rules.historyMost, heldMost = _rules.heldMost;

  core.HostingLimits get record => (
    disk: disk, up: up, down: down, month: month, resetDay: resetDay, wifiOnly: wifiOnly, drive: drive,
    directWhenDown: directWhenDown, public: public, storagePay: storagePay,
    shares: [for (final e in shares.entries) (room: e.key, weight: e.value)],
  );

  Map<String, Object?> toJson() => jsonDecode(encode()) as Map<String, Object?>;
  String encode() => core.hostingWrite(record);

  static Map<String, Object?> _encodable(Map source) => {
    for (final e in source.entries)
      if (e.key is String && (e.value is String || e.value is bool || (e.value is num && (e.value as num).isFinite)))
        e.key as String: e.value,
  };

  static HostLimits? fromJson(Object? j) {
    if (j is! Map) return null;
    try {
      return decode(jsonEncode(j));
    } on JsonUnsupportedObjectError {
      return decode(jsonEncode({..._encodable(j), 'shares': sharesOf(j['shares'])}));
    }
  }

  static HostLimits? decode(String text) {
    final x = core.hostingLimits(text);
    return x == null ? null : HostLimits.fromRecord(x);
  }

  factory HostLimits.fromRecord(core.HostingLimits x) {
    return HostLimits(disk: x.disk, up: x.up, down: x.down, month: x.month, resetDay: x.resetDay, wifiOnly: x.wifiOnly, drive: x.drive,
      directWhenDown: x.directWhenDown, public: x.public, storagePay: x.storagePay,
      shares: {for (final w in x.shares) w.room: w.weight});
  }

  HostLimits copyWith({int? disk, int? up, int? down, int? month, int? resetDay, bool? wifiOnly, String? drive, bool? directWhenDown, bool? public, Map<String, int>? shares, bool? storagePay}) =>
      HostLimits(disk: disk ?? this.disk, up: up ?? this.up, down: down ?? this.down, month: month ?? this.month, resetDay: resetDay ?? this.resetDay, wifiOnly: wifiOnly ?? this.wifiOnly, drive: drive ?? this.drive, directWhenDown: directWhenDown ?? this.directWhenDown, public: public ?? this.public, shares: shares ?? this.shares, storagePay: storagePay ?? this.storagePay);

  @override
  bool operator ==(Object other) => other is HostLimits && other.encode() == encode();

  @override
  int get hashCode => encode().hashCode;
}

/// What a room is named by in every grant and count (the contract's room hash): the hex SHA-256 of the UTF-8 of its id
/// as the hub knows it (`Circle.room`, a space's room, a Files space's id), as the relay counts it (services/relay/lib/host_limits.dart).
String roomHashOf(String room) => core.hostingRoom(room);
