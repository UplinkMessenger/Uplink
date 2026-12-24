import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:uplink_crypto/crypto.dart';
import 'vault.dart';

/// The only portion of a share that can enter chat history or notifications.
/// A reference does not convey authority. The owner's device authorizes every read.
class VaultCard {
  VaultCard(this.id, this.once, this.expires);
  final String id;
  final bool once;
  final int expires;
  String get text =>
      '🔐 Shared login · Uplink Vault\nvault:1:$id:${once ? 1 : 0}:$expires';
  static VaultCard? parse(String text) {
    if (text.length > 110) return null;
    final m = RegExp(
      r'^🔐 Shared login · Uplink Vault\nvault:1:([0-9a-f]{32}):([01]):(0|[0-9]{13})$',
    ).firstMatch(text);
    return m == null ? null : VaultCard(m[1]!, m[2] == '1', int.parse(m[3]!));
  }
}

typedef VaultWire = Future<void> Function(String peer, Json packet);

class _Pending {
  _Pending(this.peer, this.grant, this.deadline);
  final String peer, grant;
  final int deadline;
  final keys = NetKeys.generate();
  final done = Completer<DeliveryView>();
}

/// Runs only during a locally authenticated session, on top of Uplink's
/// authenticated friend channel. Responses are also sealed to an ephemeral
/// per-request key, so delayed packets cannot unlock in a later session.
class VaultExchange {
  VaultExchange(
    this.vault,
    this.verified,
    this.send, {
    this.onChanged,
    this.onSpent,
    this.now = nowMs,
  });
  final Vault vault;
  final bool Function(String peer) verified;
  final VaultWire send;
  final void Function(String peer, String grant)? onChanged;
  final void Function()? onSpent;
  final int Function() now;
  final _pending = <String, _Pending>{};
  final _answering = <String>{};
  bool _closed = false;

  bool _allowed(String peer) =>
      !_closed &&
      !vault.closed &&
      vaultId(peer) &&
      peer != vault.account &&
      verified(peer);

  Future<DeliveryView> request(String peer, String grant) async {
    if (!_allowed(peer) || !vaultId(grant) || _pending.isNotEmpty) denied();
    final id = newVaultId();
    final p = _pending[id] = _Pending(peer, grant, now() + 15000);
    try {
      unawaited(
        send(peer, {
          'op': 'get',
          'grant': grant,
          'request': id,
          'key': base64Encode(p.keys.public),
          'until': p.deadline,
        }).catchError((Object _) {
          if (!p.done.isCompleted) {
            p.done.completeError(const VaultUnavailable());
          }
        }),
      );
      final result = await p.done.future.timeout(const Duration(seconds: 15));
      if (!_allowed(peer) ||
          p.deadline <= now() ||
          (result.expires != 0 && result.expires <= now())) {
        denied();
      }
      return result;
    } finally {
      _pending.remove(id);
    }
  }

  Uint8List _key(
    NetKeys mine,
    Uint8List theirs,
    String owner,
    String viewer,
    String grant,
    String request,
  ) {
    final shared = NetCrypto.conversationKey(mine, theirs);
    if (shared == null) denied();
    try {
      return NetCrypto.derive(
        shared,
        'vault-v1/$owner/$viewer/$grant/$request',
      );
    } finally {
      shared.fillRange(0, shared.length, 0);
    }
  }

  Future<void> receive(String peer, Json packet) async {
    try {
      if (!_allowed(peer)) return;
      final grant = packet['grant'];
      if (!vaultId(grant)) return;
      if (packet['op'] == 'changed') {
        onChanged?.call(peer, grant);
        return;
      }
      final id = packet['request'], raw = packet['key'];
      if (!vaultId(id) || raw is! String || raw.length != 44) return;
      final pub = base64Decode(raw);
      if (packet['op'] == 'reply') {
        final p = _pending[id];
        final box = packet['box'];
        if (p == null ||
            p.peer != peer ||
            p.grant != grant ||
            p.done.isCompleted ||
            p.deadline <= now() ||
            box is! String ||
            box.length > 150000) {
          return;
        }
        final key = _key(p.keys, pub, peer, vault.account, grant, id);
        try {
          final data = openJson(key, base64Decode(box));
          p.done.complete(DeliveryView.read(data));
        } finally {
          key.fillRange(0, key.length, 0);
        }
        return;
      }
      final until = packet['until'];
      if (packet['op'] != 'get' ||
          until is! int ||
          until <= now() ||
          until > now() + 30000 ||
          !vault.grants.any(
            (g) => g.id == grant && g.peer == peer && g.active(now()),
          ) ||
          !_answering.add(peer)) {
        return;
      }
      try {
        final keys = NetKeys.generate();
        final key = _key(keys, pub, vault.account, peer, grant, id);
        try {
          bool current() => _allowed(peer) && until > now();
          final data = await vault.redeem(grant, peer, verified: current);
          if (!current() || (data.expires != 0 && data.expires <= now())) {
            return;
          }
          final box = base64Encode(sealJson(key, data.toJson()));
          if (data.once) onSpent?.call();
          await send(peer, {
            'op': 'reply',
            'request': id,
            'grant': grant,
            'key': base64Encode(keys.public),
            'box': box,
          });
        } finally {
          key.fillRange(0, key.length, 0);
        }
      } finally {
        _answering.remove(peer);
      }
    } catch (_) {
      // Invalid, stale, revoked and unknown grants all get the same silence.
    }
  }

  Future<void> changed(Grant grant) async {
    if (!_allowed(grant.peer)) return;
    try {
      await send(grant.peer, {'op': 'changed', 'grant': grant.id});
    } catch (_) {}
  }

  void close() {
    _closed = true;
    for (final p in _pending.values) {
      if (!p.done.isCompleted) p.done.completeError(const VaultUnavailable());
    }
    _pending.clear();
  }
}
