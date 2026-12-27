// The exchange behind Drop and Share Location: the receiver gives a fresh key before anything leaves the sender.
// Knows nothing of the app or the network. lib/drop/host.dart sends its packets and checks who they are from.
import 'dart:async';
import 'dart:convert';

import 'package:uplink_core/uplink_core.dart' as core;
import '../app_core.dart';

typedef Json = Map<String, dynamic>;
typedef Permit = bool Function();
typedef Transmit = Future<bool> Function(String peer, Json packet);

class Pin {
  const Pin(this.lat, this.lon, {this.area = false});
  final double lat, lon;
  final bool area;
  bool get valid => core.dropPoint(lat: lat, lon: lon, area: false) != null;
  Pin rounded(bool coarse) {
    if (!coarse) return this;
    return _from(core.dropPoint(lat: lat, lon: lon, area: true)) ?? this;
  }
  String get label => '${lat.toStringAsFixed(area ? 2 : 5)}, ${lon.toStringAsFixed(area ? 2 : 5)}';
  Json get json => {'lat': lat, 'lon': lon, 'area': area};

  static Pin? _from(core.DropPoint? p) => p == null ? null : Pin(p.lat, p.lon, area: p.area);
  static Pin? entered(String text) => _from(core.dropEntered(text));

  static Pin? parse(Json json) {
    try {
      return _from(core.dropReadPoint(jsonEncode(json)));
    } on JsonUnsupportedObjectError {
      return null;
    }
  }
}

bool validParcel(Json data, {required bool location}) {
  try {
    return core.dropFits(jsonEncode(data), location);
  } on JsonUnsupportedObjectError {
    return false;
  }
}

String randomId() => core.dropId();
bool validId(Object? v) => v is String && core.dropValidId(v);
int clock() => DateTime.now().millisecondsSinceEpoch;

/// The host checks the grant again before using any reply from the core.
class TransferWire {
  TransferWire({
    required this.account,
    required this.device,
    required this.location,
    required this.permit,
    required this.send,
    required this.accept,
    this.clipboard,
    this.now = clock,
    AppCore? seat,
  }) : _own = seat == null,
       _seat = seat ?? AppCore(now: () => DateTime.fromMillisecondsSinceEpoch(now())) {
    _wire = _seat.takeDrop(_finish);
    _seat.running.add(
      _part = core.CorePart(
        begin: (running) {
          _clear();
          running.dropBegin(wire: _wire, account: account, device: device, location: location).ignore();
        },
      ),
    );
  }

  final AppCore _seat;
  final bool _own;
  late final int _wire;
  late final core.CorePart _part;
  final String account, device;
  final bool location;
  final Permit permit;
  final Transmit send;
  final void Function(String peer, Json data, bool pulled) accept;
  final Future<String?> Function()? clipboard;
  final int Function() now;
  final _grants = <String, ({Permit check, int until})>{};
  final _pending = <String, Completer<bool>>{};
  bool _closed = false;
  bool get active => !_closed && permit();

  void _finish(String id, bool taken) {
    final waiting = _pending.remove(id);
    if (waiting != null) waiting.complete(taken && active && (_grants[id]?.check() ?? false));
  }

  void _clear() {
    for (final waiting in _pending.values) {
      waiting.complete(false);
    }
    _pending.clear();
    _grants.clear();
  }

  bool _granted(int until, Permit check) =>
      core.dropGranted(current: active, permitted: check(), now: now(), until: until);

  void prune() {
    if (!active) return close();
    final gone = [
      for (final MapEntry(key: slot, :value) in _grants.entries)
        if (!_granted(value.until, value.check)) slot,
    ];
    if (gone.isEmpty) return;
    for (final slot in gone) {
      _grants.remove(slot);
      _finish(slot, false);
    }
    _seat.running.dropCancel(_wire, gone).ignore();
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _clear();
    _seat.releaseDrop(_wire);
    _seat.running.remove(_part);
    if (_own) {
      _seat.end().ignore();
    } else {
      _seat.running.dropClose(_wire).ignore();
    }
  }

  Future<bool> offer(String peer, Json? data, Permit current) async {
    prune();
    if (!active || !current()) return false;
    String? slot;
    var taken = false;
    try {
      final offer = await _seat.running.dropOffer(wire: _wire, peer: peer, body: data == null ? null : jsonEncode(data));
      final grant = offer?.grant;
      if (grant == null || !active) return false;
      final id = slot = grant.slot;
      if (!_granted(grant.until, current)) return false;
      _grants[id] = (check: current, until: grant.until);
      final done = _pending[id] = Completer<bool>();
      final packet = jsonDecode(offer!.packet!) as Json;
      if (!await send(peer, packet).timeout(Duration(milliseconds: grant.timeout))) return false;
      taken = await done.future;
      return taken;
    } catch (_) {
      return false;
    } finally {
      if (core.dropRelease(slot: slot, taken: taken, closed: _closed) case final released?) {
        _grants.remove(released);
        _pending.remove(released);
        _seat.running.dropCancel(_wire, [released]).ignore();
      }
    }
  }

  Future<void> receive(String peer, Json packet, Permit current) async {
    try {
      prune();
      if (!active || !current()) return;
      final encoded = jsonEncode(packet);
      final slot = core.dropSlot(peer, encoded);
      if (slot == null) return;
      final grant = _grants[slot];
      bool allowed({bool arrived = false}) {
        final live = active;
        final requested = live && current();
        return core.dropDelivery(
          active: live,
          current: requested,
          until: grant?.until,
          now: now(),
          arrived: arrived,
          permitted: requested && (grant?.check() ?? true),
        );
      }
      final reply = await _seat.running.dropReceive(wire: _wire, peer: peer, packet: encoded);
      if (reply == null || !allowed()) return;
      var text = reply.packet;
      if (reply.clipboard case final number?) {
        final value = await clipboard?.call();
        if (!allowed()) return;
        text = await _seat.running.dropClipboard(wire: _wire, number: number, words: value);
      }
      if (reply.arrived case final arrived?) {
        if (!allowed(arrived: true)) return;
        _grants.remove(slot);
        accept(peer, jsonDecode(arrived) as Json, reply.pulled);
      }
      if (text == null || !allowed()) return;
      final answer = jsonDecode(text) as Json;
      if (reply.grant case final opened?) {
        _grants[opened.slot] = (check: current, until: opened.until);
      }
      await send(peer, answer);
    } catch (_) {
      // An unreadable packet or a route that went away has no effect.
    }
  }
}
