// The exchange behind Drop and Share Location: the receiver gives a fresh key before anything leaves the sender.
// Knows nothing of the app or the network. lib/drop/host.dart sends its packets and checks who they are from.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../friends/file_card.dart';
import 'package:uplink_crypto/crypto.dart';

typedef Json = Map<String, dynamic>;
typedef Permit = bool Function();
typedef Transmit = Future<bool> Function(String peer, Json packet);

class Pin {
  const Pin(this.lat, this.lon, {this.area = false});
  final double lat, lon;
  final bool area;
  bool get valid =>
      lat.isFinite && lon.isFinite && lat.abs() <= 90 && lon.abs() <= 180;
  Pin rounded(bool coarse) => coarse
      ? Pin((lat * 100).round() / 100, (lon * 100).round() / 100, area: true)
      : this;
  String get label =>
      '${lat.toStringAsFixed(area ? 2 : 5)}, ${lon.toStringAsFixed(area ? 2 : 5)}';
  Json get json => {'lat': lat, 'lon': lon, 'area': area};

  static Pin? parse(Json json) {
    if (json.length != 3 ||
        json['lat'] is! num ||
        json['lon'] is! num ||
        json['area'] is! bool) {
      return null;
    }
    final p = Pin(
      (json['lat'] as num).toDouble(),
      (json['lon'] as num).toDouble(),
      area: json['area'] as bool,
    );
    if (!p.valid) return null;
    final q = p.rounded(p.area);
    return q.lat == p.lat && q.lon == p.lon ? q : null;
  }
}

bool validParcel(Json data, {required bool location}) {
  if (location) return Pin.parse(data) != null;
  if (data.length != 1) return false;
  final text = data['text'];
  if (text is String) {
    return text.isNotEmpty && utf8.encode(text).length <= 16384;
  }
  final files = FileCard.fromJson(data['files']);
  return files != null &&
      files.files.every((f) => f.sha.isNotEmpty && f.size <= 512 * 1024 * 1024);
}

String randomId() => NetCrypto.hex(NetCrypto.randomBytes(16));
bool validId(Object? v) =>
    v is String && v.length == 32 && RegExp(r'^[0-9a-f]+$').hasMatch(v);
int clock() => DateTime.now().millisecondsSinceEpoch;

class _Session {
  _Session(this.peer, this.end, this.permit, {this.data, this.pull = false});
  final String peer;
  final int end;
  final Permit permit;
  final Json? data;
  final bool pull;
  final keys = NetKeys.generate();
  String get public => base64Encode(keys.public);
  final receipts = <String, String>{};
  final done = Completer<bool>();
  void finish(bool ok) {
    if (!done.isCompleted) done.complete(ok);
  }
}

/// Only the host can feed this exchange, after verifying the sealed route
/// and (for account broadcasts) the sending device. The recipient contributes
/// a fresh key before any content leaves the sender. Even other devices in
/// the same room receive only a device-bound ciphertext.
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
  });
  final String account, device;
  final bool location;
  final Permit permit;
  final Transmit send;
  final void Function(String peer, Json data, bool pulled) accept;
  final Future<String?> Function()? clipboard;
  final int Function() now;
  final _sessions = <String, _Session>{};
  final _seen = <String, int>{};
  bool _closed = false;
  bool get active => !_closed && permit();
  static const lifetime = 15000;
  void prune() {
    _seen.removeWhere((_, until) => until <= now());
    _sessions.removeWhere((_, s) {
      if (_valid(s)) return false;
      s.finish(false);
      return true;
    });
  }

  void close() {
    _closed = true;
    for (final s in _sessions.values) {
      s.finish(false);
    }
    _sessions.clear();
    _seen.clear();
  }

  bool _valid(_Session s) => active && s.permit() && s.end > now();

  Future<bool> offer(String peer, Json? data, Permit current) async {
    prune();
    final pull = data == null;
    if (!active ||
        !current() ||
        _sessions.length >= 32 ||
        !validId(peer) ||
        (pull && (location || peer != account)) ||
        (location && peer == account) ||
        (data != null && !validParcel(data, location: location))) {
      return false;
    }
    final id = randomId();
    final s = _sessions[id] = _Session(
      peer,
      now() + lifetime,
      current,
      data: data,
      pull: pull,
    );
    try {
      if (!await send(peer, {
        'op': pull ? 'pull' : 'offer',
        'd': device,
        'id': id,
        'until': s.end,
        if (pull) 'key': s.public,
      }).timeout(const Duration(seconds: 5))) {
        return false;
      }
      return await s.done.future.timeout(
        Duration(milliseconds: (s.end - now()).clamp(0, lifetime)),
        onTimeout: () => false,
      );
    } catch (_) {
      return false;
    } finally {
      // A push may still be claimed by more than one connected device.
      if (pull || !s.done.isCompleted || !_valid(s)) _sessions.remove(id);
    }
  }

  Uint8List _key(_Session s, String public, String binding) {
    if (public.length != 44) throw const FormatException();
    final other = base64Decode(public);
    if (!NetCrypto.isPoint(other)) throw const FormatException();
    final secret = NetCrypto.conversationKey(s.keys, other);
    if (secret == null) throw const FormatException();
    try {
      return NetCrypto.derive(
        secret,
        '${location ? "pin" : "drop"}/v1/$binding',
      );
    } finally {
      secret.fillRange(0, secret.length, 0);
    }
  }

  Future<void> receive(String peer, Json p, Permit current) async {
    try {
      prune();
      final d = p['d'], id = p['id'], until = p['until'], op = p['op'];
      if (!active ||
          !current() ||
          !validId(peer) ||
          d is! String ||
          !validId(d) ||
          id is! String ||
          !validId(id) ||
          d == device ||
          (location && peer == account) ||
          until is! int ||
          until <= now() ||
          until > now() + lifetime + 5000) {
        return;
      }
      Json reply(String op) => {
        'op': op,
        'd': device,
        'id': id,
        'to': d,
        'until': until,
      };
      final incoming = '$peer/$d/$id';
      if (op == 'offer' || op == 'pull') {
        if (p.containsKey('to') ||
            _sessions.length >= 32 ||
            _seen.length >= 256 ||
            _seen.containsKey(incoming)) {
          return;
        }
        _seen[incoming] = until;
        final s = _Session(peer, until, current);
        if (op == 'offer') {
          _sessions[incoming] = s;
          await send(peer, {...reply('ready'), 'key': s.public});
          return;
        }
        if (location || peer != account || clipboard == null) return;
        final key = _key(
          s,
          p['key'] as String,
          'pull/$id/$account/$device/$peer/$d',
        );
        try {
          final value = await clipboard!();
          final data = {'text': value};
          if (value == null ||
              !_valid(s) ||
              !validParcel(data, location: false)) {
            return;
          }
          final box = NetCrypto.seal(key, utf8.encode(jsonEncode(data)));
          await send(peer, {
            ...reply('clipboard'),
            'box': base64Encode(box),
            'key': s.public,
          });
        } finally {
          key.fillRange(0, key.length, 0);
        }
        return;
      }
      if (p['to'] != device) return;
      final slot = op == 'data' ? incoming : id;
      final s = _sessions[slot];
      if (s == null || s.peer != peer || s.end != until || !_valid(s)) return;
      if (op == 'got' && s.receipts[d] != null && p['proof'] == s.receipts[d]) {
        s.finish(true);
        return;
      }
      if (op == 'ready' &&
          s.data != null &&
          !s.receipts.containsKey(d) &&
          s.receipts.length < 16) {
        final key = _key(
          s,
          p['key'] as String,
          'push/$id/$account/$device/$peer/$d',
        );
        try {
          final proof = s.receipts[d] = randomId();
          final clear = utf8.encode(
            jsonEncode({'proof': proof, 'body': s.data}),
          );
          if (clear.length > 32000) return;
          final box = NetCrypto.seal(key, clear);
          if (_valid(s) && current()) {
            await send(peer, {
              ...reply('data'),
              'key': s.public,
              'box': base64Encode(box),
            });
          }
        } finally {
          key.fillRange(0, key.length, 0);
        }
        return;
      }
      final pull = op == 'clipboard';
      if ((!pull && op != 'data') ||
          pull != s.pull ||
          s.data != null ||
          p['box'] is! String ||
          (p['box'] as String).length > 43000) {
        return;
      }
      final key = _key(
        s,
        p['key'] as String,
        '${pull ? "pull" : "push"}/$id/$peer/$d/$account/$device',
      );
      try {
        final clear = NetCrypto.open(key, base64Decode(p['box'] as String));
        if (clear == null) return;
        final decoded = jsonDecode(utf8.decode(clear)) as Json;
        final data = pull ? decoded : decoded['body'] as Json;
        if (!validParcel(data, location: location) ||
            (pull && data['text'] is! String) ||
            (!pull && !validId(decoded['proof'])) ||
            !_valid(s) ||
            !current()) {
          return;
        }
        _sessions.remove(slot);
        accept(peer, data, pull);
        if (pull) {
          s.finish(true);
        } else {
          await send(peer, {...reply('got'), 'proof': decoded['proof']});
        }
      } finally {
        key.fillRange(0, key.length, 0);
      }
    } catch (_) {
      // A malformed, unauthenticated or stale packet has no visible effect.
    }
  }
}
