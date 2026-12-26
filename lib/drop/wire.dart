// The exchange behind Drop and Share Location: the receiver gives a fresh key before anything leaves the sender.
// Knows nothing of the app or the network. lib/drop/host.dart sends its packets and checks who they are from.
import 'dart:async';
import 'dart:convert';

import 'package:uplink_core/uplink_core.dart' as core;
import '../app_core.dart';
import 'package:uplink_crypto/crypto.dart';

typedef Json = Map<String, dynamic>;
typedef Permit = bool Function();
typedef Transmit = Future<bool> Function(String peer, Json packet);

class Pin {
  const Pin(this.lat, this.lon, {this.area = false});
  final double lat, lon;
  final bool area;
  bool get valid => lat.isFinite && lon.isFinite && lat.abs() <= 90 && lon.abs() <= 180;
  Pin rounded(bool coarse) => coarse ? Pin((lat * 100).round() / 100, (lon * 100).round() / 100, area: true) : this;
  String get label => '${lat.toStringAsFixed(area ? 2 : 5)}, ${lon.toStringAsFixed(area ? 2 : 5)}';
  Json get json => {'lat': lat, 'lon': lon, 'area': area};

  static Pin? parse(Json json) {
    if (json.length != 3 || json['lat'] is! num || json['lon'] is! num || json['area'] is! bool) {
      return null;
    }
    final p = Pin((json['lat'] as num).toDouble(), (json['lon'] as num).toDouble(), area: json['area'] as bool);
    if (!p.valid) return null;
    final q = p.rounded(p.area);
    return q.lat == p.lat && q.lon == p.lon ? q : null;
  }
}

bool validParcel(Json data, {required bool location}) {
  try {
    return core.dropFits(jsonEncode(data), location);
  } on JsonUnsupportedObjectError {
    return false;
  }
}

String randomId() => NetCrypto.hex(NetCrypto.randomBytes(16));
bool validId(Object? v) => v is String && v.length == 32 && RegExp(r'^[0-9a-f]+$').hasMatch(v);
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

  void prune() {
    if (!active) return close();
    final gone = [
      for (final MapEntry(key: slot, :value) in _grants.entries)
        if (value.until <= now() || !value.check()) slot,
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
      final text = await _seat.running.dropOffer(wire: _wire, peer: peer, body: data == null ? null : jsonEncode(data));
      if (text == null || !active) return false;
      final packet = jsonDecode(text) as Json;
      final id = slot = packet['id'] as String;
      final until = packet['until'] as int;
      if (!current() || until <= now()) return false;
      _grants[id] = (check: current, until: until);
      final done = _pending[id] = Completer<bool>();
      if (!await send(peer, packet).timeout(const Duration(seconds: 5))) return false;
      taken = await done.future;
      return taken;
    } catch (_) {
      return false;
    } finally {
      if (slot != null && !taken && !_closed) {
        _grants.remove(slot);
        _pending.remove(slot);
        _seat.running.dropCancel(_wire, [slot]).ignore();
      }
    }
  }

  Future<void> receive(String peer, Json packet, Permit current) async {
    try {
      prune();
      if (!active || !current()) return;
      final id = packet['id'], op = packet['op'];
      final slot = op == 'data' ? '$peer/${packet['d']}/$id' : id;
      final grant = _grants[slot];
      bool allowed() => active && current() && (grant == null || (grant.until > now() && grant.check()));
      final reply = await _seat.running.dropReceive(wire: _wire, peer: peer, packet: jsonEncode(packet));
      if (reply == null || !allowed()) return;
      var text = reply.packet;
      if (reply.clipboard case final number?) {
        final value = await clipboard?.call();
        if (!allowed()) return;
        text = await _seat.running.dropClipboard(wire: _wire, number: number, words: value);
      }
      if (reply.arrived case final arrived?) {
        if (grant == null || !allowed()) return;
        _grants.remove(slot);
        accept(peer, jsonDecode(arrived) as Json, reply.pulled);
      }
      if (text == null || !allowed()) return;
      final answer = jsonDecode(text) as Json;
      if (answer['op'] == 'ready') {
        _grants['$peer/${packet['d']}/$id'] = (check: current, until: answer['until'] as int);
      }
      await send(peer, answer);
    } catch (_) {
      // An unreadable packet or a route that went away has no effect.
    }
  }
}
