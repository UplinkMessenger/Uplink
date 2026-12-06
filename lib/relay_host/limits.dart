import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../net/crypto.dart';

/// A circle relay's limits (docs/CIRCLE_RELAYS.md, "Contracts between the stages", Limits): what its host chose in
/// Settings › Host Relay's wizard, kept as `limits.json` in the relay's folder, which the relay reads as it starts
/// (relay/lib/host_limits.dart reads the same JSON; test/relay_host_limits_test.dart holds the two to it). Pure, so the
/// screens draw it in any build: the file itself is read and written by lib/relay_host/relay_host_io.dart
/// ([relayLimitsFile]), the one file that may name the relay.
///
/// `{"v":1,"disk":…,"up":…|0,"down":…|0,"month":…|0,"resetDay":1-28,"wifiOnly":bool,"drive":"<path>","directWhenDown":bool,"public":bool}`: sizes in
/// bytes, rates in bytes a second, 0 meaning no cap.
@immutable
class HostLimits {
  const HostLimits({required this.disk, this.up = 0, this.down = 0, this.month = 0, this.resetDay = 1, this.wifiOnly = false, this.drive = '', this.directWhenDown = false, this.public = false});

  static const version = 1;

  /// The least disk a relay may be given: 1 GB, as the app shows sizes.
  static const leastDisk = 1000000000;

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
  /// down (docs/CIRCLE_RELAYS.md, `direct`); off unless chosen. Offers carry the device's Direct node id only when on.
  final bool directWhenDown;

  /// Whether the host shares the relay with everyone on Uplink besides its circles (docs/CIRCLE_RELAYS.md, section 8,
  /// stage 7); off unless chosen.
  final bool public;

  /// Its split of [disk]: history 20%, Files 70%, held DMs 10%.
  int get historyBytes => disk * 20 ~/ 100;
  int get filesBytes => disk * 70 ~/ 100;
  int get heldBytes => disk - historyBytes - filesBytes;

  Map<String, Object?> toJson() => {'v': version, 'disk': disk, 'up': up, 'down': down, 'month': month, 'resetDay': resetDay, 'wifiOnly': wifiOnly, 'drive': drive, 'directWhenDown': directWhenDown, 'public': public};

  String encode() => jsonEncode(toJson());

  /// What [j] says, where it is limits of a version this reads and [disk] is at least [leastDisk]; null otherwise.
  static HostLimits? fromJson(Object? j) {
    if (j is! Map || j['v'] != version) return null;
    int n(String k) {
      final v = j[k];
      return v is num && v >= 0 && v.isFinite ? v.toInt() : -1;
    }

    final disk = n('disk'), up = n('up'), down = n('down'), month = n('month'), day = n('resetDay');
    if (disk < leastDisk || up < 0 || down < 0 || month < 0 || day < 1 || day > 28) return null;
    final drive = j['drive'];
    return HostLimits(disk: disk, up: up, down: down, month: month, resetDay: day, wifiOnly: j['wifiOnly'] == true, drive: drive is String ? drive : '', directWhenDown: j['directWhenDown'] == true, public: j['public'] == true);
  }

  static HostLimits? decode(String text) {
    if (text.isEmpty) return null;
    try {
      return fromJson(jsonDecode(text));
    } catch (_) {
      return null;
    }
  }

  HostLimits copyWith({int? disk, int? up, int? down, int? month, int? resetDay, bool? wifiOnly, String? drive, bool? directWhenDown, bool? public}) =>
      HostLimits(disk: disk ?? this.disk, up: up ?? this.up, down: down ?? this.down, month: month ?? this.month, resetDay: resetDay ?? this.resetDay, wifiOnly: wifiOnly ?? this.wifiOnly, drive: drive ?? this.drive, directWhenDown: directWhenDown ?? this.directWhenDown, public: public ?? this.public);

  @override
  bool operator ==(Object other) => other is HostLimits && other.encode() == encode();

  @override
  int get hashCode => encode().hashCode;
}

/// What a room is named by in every grant and count (the contract's room hash): the hex SHA-256 of the UTF-8 of its id
/// as the hub knows it (`Circle.room`, a space's room, a Files space's id), as the relay counts it (relay/lib/host_limits.dart).
String roomHashOf(String room) => NetCrypto.hex(NetCrypto.sha256(utf8.encode(room)));
