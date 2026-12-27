import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart';
import 'package:uplink_routes/carrier.dart';
import 'package:uplink_routes/lan/lan_wire.dart';
import 'package:uplink_routes/lora/lora_carrier.dart' show MeshLink;

import 'switchboard.dart' show CoreCarrier;

/// A view for Settings and the switchboard. The core sends on its own links.
abstract class _Nearby implements Carrier, CoreCarrier {
  _Nearby(this.host);

  final NearbyHost host;
  Core get core => host.running;
  @override
  final ValueNotifier<CarrierState> state = ValueNotifier(CarrierState.off);
  @override
  String? problem;
  @override
  Stream<Arrived> get arrived => const Stream.empty();
  @override
  Future<Handed> send(Peer peer, Uint8List packet) => throw StateError('Send by the switchboard');

  bool _wanted = false;
  CorePart? _part;
  Future<void> _tell();

  @override
  Future<void> start() {
    _wanted = true;
    if (_part != null) return _tell();
    late Future<void> began;
    core.add(_part = CorePart(begin: (_) => began = _tell()));
    return began;
  }

  @override
  Future<void> stop() async {
    _wanted = false;
    if (_part case final part?) {
      core.remove(part);
      _part = null;
      await _tell();
    }
  }
}

class LanCarrier extends _Nearby implements LiveLinks {
  LanCarrier(super.host, this._ground, {required this.computer, required this.reached}) {
    host._lan = this;
    _watch = core.lanNow().listen(_now);
  }
  final LanGround _ground;
  final bool computer;
  final VoidCallback reached;
  static const routeId = 'lan';
  @override
  String get id => routeId;
  @override
  String get name => 'Local network';
  @override
  String get about =>
      "Straight between your devices and your friends' while they are on the same Wi-Fi or wired network as this one, with no server and no internet. Their devices learn this device's address on that network. The network sees that a copy of the app is here, never who you are or what is said.";
  @override
  CarrierTraits get traits => const CarrierTraits(maxPacket: packetMost);

  late final StreamSubscription<LanNow> _watch;
  LanNow? _last;
  final changed = ValueNotifier<int>(0);
  void _now(LanNow now) {
    final before = _last?.changed ?? 0;
    _last = now;
    problem = switch (now.state) {
      LanState.unavailable => "The local network can't be used on this device now.",
      LanState.noNetwork => 'This device is on no Wi-Fi or wired network of the kind this route uses now.',
      LanState.noBroadcast => 'Nothing can be said on the local network now: this device is on none, or its system settings keep Uplink off the local network.',
      _ => null,
    };
    state.value = switch (now.state) {
      LanState.off => CarrierState.off,
      LanState.connecting => CarrierState.connecting,
      LanState.up => CarrierState.up,
      _ => CarrierState.down,
    };
    changed.value++;
    if (now.changed != 0 && now.changed != before) reached();
  }

  int get seen => _last?.seen ?? 0;
  List<LanLink> get links => _last?.links ?? const [];
  @override
  bool reaches(Peer peer) => _last?.reachable.contains(peer.id) ?? false;
  @override
  bool linked(Peer peer) => links.any((link) => link.peer == peer.id);
  @override
  bool get linkedToSomeone => _last?.others ?? false;
  @override
  Future<Handed> sendLinked(Peer peer, Uint8List packet) => send(peer, packet);
  @override
  Future<Handed> sendOn(Peer peer, Object? line, Uint8List packet) => send(peer, packet);

  bool _away = false, _invisible = false;
  void setMode(String mode) {
    _invisible = mode == 'invisible';
    if (_wanted) unawaited(_tell());
  }

  void setAway(bool away) {
    _away = away;
    if (_wanted) unawaited(_tell());
  }

  void networkChanged() => unawaited(core.lanChanged());
  void refresh() => unawaited(core.lanRefresh());
  @override
  Future<void> _tell() => core.lanStart(wanted: _wanted, computer: computer, invisible: _invisible, away: _away);

  int _session = 0;
  final _wires = <int, LanWire>{};
  LanAir? _air;
  LanDoor? _door;
  Future<void> _closing = Future.value();

  Future<int> _listen(int session) async {
    _close();
    _session = session;
    await _closing;
    if (_session != session) return 0;
    try {
      final air = await _ground.air(
        (bytes, address) {
          if (_session == session) unawaited(core.lanHeard(session: session, address: address, bytes: bytes));
        },
        lost: () {
          if (_session == session) unawaited(core.lanLost(session));
        },
      );
      if (_session != session) {
        await air.close();
        return 0;
      }
      _air = air;
      final door = await _ground.door((wire) async {
        var line = 0;
        try {
          if (_session == session) line = await core.lanAccept(session, wire.address);
        } finally {
          _hold(session, line, wire);
        }
      });
      if (_session != session) {
        await door.close();
        return 0;
      }
      _door = door;
      return door.port;
    } catch (_) {
      if (_session == session) _close();
      return 0;
    }
  }

  void _hold(int session, int line, LanWire wire) {
    if (line == 0 || _session != session) {
      wire.close().ignore();
      return;
    }
    _wires[line] = wire;
    unawaited(_read(session, line, wire));
  }

  Future<void> _read(int session, int line, LanWire wire) async {
    try {
      // The socket wrapper presents complete frames. Restore its length prefix
      // at the boundary for the core's stream reader.
      await for (final frame in wire.frames) {
        if (_wires[line] != wire) return;
        await core.lanBytes(session: session, line: line, bytes: LanFramer.wrap(frame));
      }
    } catch (_) {
      // A socket error is the end of this connection too.
    } finally {
      if (_wires[line] == wire) {
        _wires.remove(line);
        wire.close().ignore();
        unawaited(core.lanClosed(session, line));
      }
    }
  }

  void _close() {
    _session = 0;
    final closing = [_closing, if (_air case final air?) air.close(), if (_door case final door?) door.close(), for (final wire in _wires.values) wire.close()];
    _air = null;
    _door = null;
    _wires.clear();
    _closing = Future.wait(closing).then<void>((_) {}, onError: (_) {});
  }

  Future<void> dispose() async {
    try {
      await stop();
    } finally {
      if (host._lan == this) host._lan = null;
      _close();
      await _watch.cancel();
      await _closing;
      _last = null;
      state.value = CarrierState.off;
    }
  }
}

class LoraCarrier extends _Nearby {
  LoraCarrier(super.host, this._link) {
    host._radio = this;
    _watch = core.loraNow().listen(_now);
  }
  final MeshLink _link;
  static const routeId = 'lora', hostChoice = 'lora_host', usb = 'usb', hello = 'loraHi';
  static String nodeName(int node) => radioName(node);

  @override
  String get id => routeId;
  @override
  String get name => 'LoRa';
  @override
  String get about =>
      'By radio, through a Meshtastic board on your network. Needs no internet or phone signal and reaches a few kilometres, further where other boards pass it on. Slow, so only small things go this way.';
  @override
  CarrierTraits get traits => const CarrierTraits(maxPacket: 200, maxParts: 6, live: false);
  @override
  bool reaches(Peer peer) => state.value == CarrierState.up && peer.key != null;

  late final StreamSubscription<RadioNow> _watch;
  final heard = ValueNotifier<int>(0);
  Map<String, int> _nodes = const {};
  Iterable<String> get heardFrom => _nodes.keys;
  int? nodeOf(String id) => _nodes[id];

  void _now(RadioNow now) {
    _nodes = {for (final item in now.heard) item.peer: item.node};
    problem = switch (now.state) {
      RadioState.unreachable => 'The LoRa board at ${_link.label} could not be reached',
      RadioState.silent => 'The LoRa board at ${_link.label} did not answer',
      RadioState.restarted => 'The LoRa board at ${_link.label} restarted',
      RadioState.lost => 'The link to the LoRa board at ${_link.label} was lost',
      RadioState.writeFailed => 'The LoRa board at ${_link.label} could not be written to',
      _ => null,
    };
    state.value = switch (now.state) {
      RadioState.off => CarrierState.off,
      RadioState.connecting => CarrierState.connecting,
      RadioState.up => CarrierState.up,
      _ => CarrierState.down,
    };
    heard.value++;
  }

  @override
  Future<void> _tell() => core.loraStart(_wanted);
  int _session = 0;
  StreamSubscription<List<int>>? _sub;
  Future<void>? _opening;
  Future<void> _closing = Future.value();

  Future<bool> _open(int session) async {
    _close();
    _session = session;
    await _closing;
    if (_session != session) return false;
    try {
      await (_opening = _link.open());
      if (_session != session) return false;
      void lost() {
        if (_session == session) unawaited(core.loraLost(session));
      }

      _sub = _link.bytes.listen(
        (bytes) {
          if (_session == session) unawaited(core.loraHeard(session, Uint8List.fromList(bytes)));
        },
        onDone: lost,
        onError: (_) => lost(),
        cancelOnError: true,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  void _close() {
    if (_session == 0) return;
    _session = 0;
    final sub = _sub, opening = _opening, closing = _closing;
    _sub = null;
    _opening = null;
    _closing = () async {
      await closing;
      await opening?.catchError((_) {});
      await sub?.cancel().catchError((_) {});
      await _link.close().catchError((_) {});
    }();
  }

  Future<void> dispose() async {
    try {
      await stop();
    } finally {
      if (host._radio == this) host._radio = null;
      _close();
      await _watch.cancel();
      await _closing;
    }
  }
}

/// The device does only I/O. Stale callbacks cannot attach to a later session.
mixin NearbyHost implements Host {
  Core get running;
  LanCarrier? _lan;
  LoraCarrier? _radio;

  @override
  Future<int> lanListen(int session, int port) async => await _lan?._listen(session) ?? 0;
  @override
  Future<List<String>> lanInterfaces(int session) async {
    final lan = _lan;
    return lan == null || lan._session != session ? const [] : lan._ground.addresses();
  }

  @override
  Future<bool> lanAnnounce(int session, List<LanBeacon> beacons) async {
    var sent = false;
    for (final beacon in beacons) {
      final lan = _lan;
      if (lan == null || lan._session != session) return false;
      if (await lan._air?.say(beacon.address, beacon.bytes) == true) sent = true;
    }
    return sent;
  }

  @override
  Future<bool> lanConnect({required int session, required int line, required String address, required int port, required int within}) async {
    final lan = _lan;
    if (lan == null || lan._session != session) return false;
    try {
      final wire = await lan._ground.dial(address, port, timeout: Duration(milliseconds: within));
      lan._hold(session, line, wire);
      return lan._session == session;
    } catch (_) {
      return false;
    }
  }

  @override
  void lanWrite({required int session, required int line, required Uint8List bytes}) {
    final lan = _lan;
    if (lan == null || lan._session != session) return;
    try {
      lan._wires[line]?.send(Uint8List.sublistView(bytes, 4));
    } catch (_) {
      lanClose(session, line);
      unawaited(running.lanClosed(session, line));
    }
  }

  @override
  void lanClose(int session, int line) {
    final lan = _lan;
    if (lan == null || lan._session != session) return;
    if (line == 0) {
      lan._close();
    } else {
      lan._wires.remove(line)?.close().ignore();
    }
  }

  @override
  Future<bool> radioOpen(int session) async => await _radio?._open(session) ?? false;
  @override
  Future<bool> radioWrite(int session, Uint8List bytes) async {
    final radio = _radio;
    if (radio == null || radio._session != session) return false;
    try {
      radio._link.write(bytes);
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  void radioClose(int session) {
    final radio = _radio;
    if (radio?._session == session) radio?._close();
  }
}
