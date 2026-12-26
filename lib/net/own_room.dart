import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:uplink_core/uplink_core.dart';

import 'hub_carrier.dart';

/// The account's own room on its relay, where its devices reach each other though each is on the relay nearest to it
/// (native/core/src/net/own.rs). A device is in it for as long as this is held, over [hub], and says as it comes in that it
/// is here ([helloKind]), so that the others know of it. What the switchboard sends the account's devices goes there too
/// (Switchboard.sendToOwn), and what they put there comes from the switchboard.
class OwnRoom {
  /// [key] is the key the account's devices share (Me.mineKey), and [device] this device's name among them. [handled] is done
  /// once everything that came so far is kept: the room is asked from there on next time. [onJoin] is told as this device
  /// comes into the room, and as it goes from it. [pace]: how long things are given, for a test.
  OwnRoom({required this.hub, required Uint8List key, String? device, this.handled, void Function()? onJoin, OwnPace? pace}) : _key = key, device = device ?? HubCarrier.device {
    final host = _host;
    host._own?._letGo();
    host._own = this;
    _core.add(_part = CorePart(begin: (core) => unawaited(core.ownBegin(link: hub.link, key: key, device: this.device, pace: pace))));
    _said = _core.ownRoom().listen((now) {
      final was = joined;
      _now = now;
      if (joined != was) onJoin?.call();
    });
  }

  /// What a device says as it comes into the room.
  static const helloKind = 'mine-here';

  /// The names of its two routes: kept in the room for a month, and to whoever is in it now.
  static const keptId = 'own', liveId = 'own-live';

  final HubCarrier hub;
  final String device;
  final Uint8List _key;
  final Future<void> Function()? handled;
  OwnRoomHost get _host => hub.core;
  Core get _core => _host.running;
  late final CorePart _part;
  late final StreamSubscription<OwnRoomNow> _said;
  OwnRoomNow _now = (room: '', joined: false, handing: false, heard: const []);

  /// The room's name on the relay.
  String get room => _now.room;

  /// Whether this device is in it on the connection held now.
  bool get joined => _now.joined;

  /// Whether what the room kept is still being handed to this device, or is not taken in yet.
  bool get handingOver => _now.handing;

  /// The account's other devices that were heard there, by their names, each with when that was last (ms), the latest last.
  Map<String, int> get heard => {for (final it in _now.heard) it.device: it.at};
  bool get siblings => _now.heard.isNotEmpty;

  /// Whether this is the room of the account whose devices share [key], on [hub].
  bool isFor(HubCarrier hub, Uint8List key) => identical(hub, this.hub) && listEquals(key, _key);

  /// Leaves the room and takes nothing more from it.
  void dispose() {
    if (!identical(_host._own, this)) return;
    _letGo();
    unawaited(_core.ownBegin(key: Uint8List(0), device: ''));
  }

  void _letGo() {
    _core.remove(_part);
    unawaited(_said.cancel());
    _host._own = null;
    _now = (room: room, joined: false, handing: false, heard: _now.heard);
  }
}

/// What the core asks of the account's own room.
mixin OwnRoomHost implements Host {
  Core get running;
  OwnRoom? _own;

  @override
  Future<bool> ownKept() async {
    try {
      await _own?.handled?.call();
      return true;
    } catch (_) {
      return false;
    }
  }
}
