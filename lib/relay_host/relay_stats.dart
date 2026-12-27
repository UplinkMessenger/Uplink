import 'dart:convert';

import 'package:meta/meta.dart';
import 'package:uplink_core/uplink_core.dart' as core;

/// Uplink Relay's headless half (UplinkMessenger/relay-app) makes the same stats and sends them as JSON
/// to the device that manages it ([toJson], [fromJson]; lib/relay_host/manage.dart).
///
/// What Settings › Host Relay's dashboard draws of a circle relay (docs/network/circle-relays.md, section 1): its traffic over
/// the last minute, hour and day, the month against its cap, what kind it was, its storage by kind and by room, its
/// hops and its drive. Counts only, by the hash of each room: never a member's name or address. Made by
/// lib/relay_host/relay_host_io.dart from the relay's own counts (services/relay/lib/traffic.dart) every few seconds while it
/// runs; pure, so any build can draw it.
@immutable
class RelayStats {
  const RelayStats({
    this.up = 0,
    this.down = 0,
    this.minute = const [],
    this.hour = const [],
    this.day = const [],
    this.month = '',
    this.monthUp = 0,
    this.monthDown = 0,
    this.monthCap = 0,
    this.resets,
    this.messages = 0,
    this.files = 0,
    this.hops = 0,
    this.history = 0,
    this.given = 0,
    this.historyBytes = 0,
    this.filesBytes = 0,
    this.heldBytes = 0,
    this.oldestKept,
    this.diskByRoom = const {},
    this.trafficByRoom = const {},
    this.hopsNow = 0,
    this.hopsAll = 0,
    this.driveFree,
    this.driveTotal,
    this.diskLow = false,
    this.capped = false,
    this.connections = 0,
  });

  static const none = RelayStats();

  /// Bytes a second now, up (out of this device) and down.
  final int up, down;

  /// Bytes each step, oldest first, up and down: a second's for the last minute, a minute's for the last hour, 15
  /// minutes' for the last day.
  final List<(int, int)> minute, hour, day;

  /// The month counted (`YYYY-MM`, the month its count started in), its bytes each way, its cap (0: none), and when it
  /// starts again.
  final String month;
  final int monthUp, monthDown, monthCap;
  final DateTime? resets;
  int get monthTotal => monthUp + monthDown;

  /// The month's bytes by kind: messages, Files spaces' files, hops for other members, and history catch-up.
  final int messages, files, hops, history;

  /// The disk given, and what is kept of it: rooms' history, Files spaces' files, DMs held for people away; when the
  /// oldest thing kept came.
  final int given, historyBytes, filesBytes, heldBytes;
  final DateTime? oldestKept;
  int get used => core.hostingTotal([historyBytes, filesBytes, heldBytes]);

  /// What each room keeps on disk, and what it moved this month both ways, by room hash.
  final Map<String, int> diskByRoom, trafficByRoom;

  /// Hops carried for other members now, and in all since it started.
  final int hopsNow, hopsAll;

  /// The drive it keeps its files on: what is free and its size, where known; whether it is within 5% of full.
  final int? driveFree, driveTotal;
  final bool diskLow;

  /// Whether the month's cap is reached: it trickles until the month starts again.
  final bool capped;

  /// Installs signed in to it now.
  final int connections;

  /// As the headless relay answers a `stats` request (lib/relay_host/manage.dart): every field by its own name, times in
  /// ms since the epoch, the series as `[[up, down], …]`; a field it doesn't have left out.
  Map<String, Object?> toJson() {
    List<List<int>> series(List<(int, int)> s) => [for (final (u, d) in s) [u, d]];
    return {
      'up': up,
      'down': down,
      'minute': series(minute),
      'hour': series(hour),
      'day': series(day),
      'month': month,
      'monthUp': monthUp,
      'monthDown': monthDown,
      'monthCap': monthCap,
      'resets': ?resets?.millisecondsSinceEpoch,
      'messages': messages,
      'files': files,
      'hops': hops,
      'history': history,
      'given': given,
      'historyBytes': historyBytes,
      'filesBytes': filesBytes,
      'heldBytes': heldBytes,
      'oldestKept': ?oldestKept?.millisecondsSinceEpoch,
      'diskByRoom': diskByRoom,
      'trafficByRoom': trafficByRoom,
      'hopsNow': hopsNow,
      'hopsAll': hopsAll,
      'driveFree': ?driveFree,
      'driveTotal': ?driveTotal,
      'diskLow': diskLow,
      'capped': capped,
      'connections': connections,
    };
  }

  /// What another device's relay said ([toJson]); what isn't a count it reads as nothing. Never throws: the answer came
  /// over the network.
  static RelayStats fromJson(Object? raw) {
    if (raw is! Map) return none;
    late final Map<String, Object?> j;
    try {
      j = jsonDecode(core.hostingStats(jsonEncode(raw))) as Map<String, Object?>;
    } on JsonUnsupportedObjectError {
      return none;
    }
    int n(String k) => j[k] as int;
    int? maybe(String k) => j[k] as int?;
    DateTime? at(String k) => j[k] is int ? DateTime.fromMillisecondsSinceEpoch(n(k)) : null;
    List<(int, int)> series(String k) => [for (final p in (j[k] as List).cast<List>()) (p[0] as int, p[1] as int)];
    Map<String, int> rooms(String k) => (j[k] as Map).cast<String, int>();
    return RelayStats(
      up: n('up'),
      down: n('down'),
      minute: series('minute'),
      hour: series('hour'),
      day: series('day'),
      month: j['month'] as String,
      monthUp: n('monthUp'),
      monthDown: n('monthDown'),
      monthCap: n('monthCap'),
      resets: at('resets'),
      messages: n('messages'),
      files: n('files'),
      hops: n('hops'),
      history: n('history'),
      given: n('given'),
      historyBytes: n('historyBytes'),
      filesBytes: n('filesBytes'),
      heldBytes: n('heldBytes'),
      oldestKept: at('oldestKept'),
      diskByRoom: rooms('diskByRoom'),
      trafficByRoom: rooms('trafficByRoom'),
      hopsNow: n('hopsNow'),
      hopsAll: n('hopsAll'),
      driveFree: maybe('driveFree'),
      driveTotal: maybe('driveTotal'),
      diskLow: j['diskLow'] == true,
      capped: j['capped'] == true,
      connections: n('connections'),
    );
  }

  /// [hashes]' share of disk and of the month's traffic: a circle's rooms together.
  int diskOf(Iterable<String> hashes) => core.hostingTotal([for (final hash in hashes) diskByRoom[hash]]);
  int trafficOf(Iterable<String> hashes) => core.hostingTotal([for (final hash in hashes) trafficByRoom[hash]]);
}

/// What the dashboard's activity log says happened: no member's name or address, a circle's name at most.
enum RelayEvent {
  started,
  paused,
  capReached,
  monthStarted,
  diskLow,
  diskOk,
  limitsChanged,
  circleOn,
  circleOff,
  offNetwork,
  backOnNetwork,
}

/// One line of the activity log.
@immutable
class RelayActivity {
  const RelayActivity(this.at, this.event, [this.circle]);
  final DateTime at;
  final RelayEvent event;

  /// The circle it was about, by its name, where it was about one.
  final String? circle;

  /// The most lines kept.
  static final most = core.hostingRelayRules().events;

  Map<String, Object?> toJson() => {'at': at.millisecondsSinceEpoch, 'e': event.name, 'c': ?circle};

  static RelayActivity? fromJson(Object? j) => readAll(jsonEncode([j])).firstOrNull;

  static List<RelayActivity> readAll(String said) => [
    for (final a in core.hostingActivity(said)) RelayActivity(DateTime.fromMillisecondsSinceEpoch(a.at), RelayEvent.values.byName(a.event), a.circle),
  ];

  static String writeAll(List<RelayActivity> all) => core.hostingLogEntries([
    for (final a in all) (at: a.at.millisecondsSinceEpoch, event: a.event.name, circle: a.circle),
  ]);
}

/// A drive the wizard offers: where it is, what is free on it and its size, and the folder the relay keeps its files
/// in there.
@immutable
class DriveChoice {
  const DriveChoice({required this.mount, required this.path, required this.total, required this.free, this.own = false, this.kept = 0});
  final String mount, path;
  final int total, free;

  /// What the relay keeps there already, which is its to keep.
  final int kept;

  /// The drive the app's own folder is on: the relay's folder is used there.
  final bool own;

  /// The most the relay may be given on it: what is free and what it keeps there already, the whole drive where it is
  /// empty (docs/network/circle-relays.md, section 9: no ceiling of its own below the drive). Within 5% of full it takes no
  /// new files.
  int get most => free + kept;
}

/// A circle the host may offer the relay to, as the wizard and the dashboard list it: its name, how many are in it,
/// its owner's name, and the hashes of its rooms (its own and its spaces'), which the relay's counts name it by.
@immutable
class HostCircle {
  const HostCircle({required this.room, required this.name, required this.members, required this.owner, this.rooms = const {}, this.mine = false});

  /// The hash of the circle's room (the contract's room hash): what the host's choice and every grant name it by.
  final String room;
  final String name;
  final int members;
  final String owner;

  /// Every room of the circle, by hash, its own among them.
  final Set<String> rooms;

  /// The host owns it.
  final bool mine;
}

/// How a circle stands with the relay: chosen here and not offered yet (until offers are sent, docs/network/circle-relays.md,
/// section 3), offered and waiting for its owner or an admin, accepted, or declined.
enum HostCircleState { chosen, waiting, accepted, declined }
