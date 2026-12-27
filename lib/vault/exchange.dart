import 'dart:async';
import 'dart:convert';
import 'package:uplink_core/uplink_core.dart' as core;
import 'vault.dart';

class VaultCard {
  VaultCard(this.id, this.once, this.expires);
  final String id;
  final bool once;
  final int expires;
  String get text => core.vaultCardText(id: id, once: once, expires: expires);
  static VaultCard? parse(String text) {
    final card = core.vaultCard(text);
    return card == null ? null : VaultCard(card.id, card.once, card.expires);
  }
}

typedef VaultWire = Future<void> Function(String peer, Json packet);

/// Routes only packets with a verified sender. Rust owns each request and its deadlines.
class VaultExchange {
  VaultExchange(
    this.vault,
    this.verified,
    this.send, {
    this.onUpdate,
    this.onSpent,
    this.onShut,
  }) {
    vault.exchange = this;
    _handed = vault.running.vaultHanded().listen(_show);
  }
  final Vault vault;
  final bool Function(String peer) verified;
  final VaultWire send;
  final void Function(DeliveryView?)? onUpdate;
  final void Function()? onSpent;
  final void Function(String)? onShut;
  List<String> _peers = const [];
  late final StreamSubscription<String> _handed;
  Completer<DeliveryView>? _first;
  bool _closed = false;

  Future<void> friends(Iterable<String> peers) {
    final candidates = core.vaultPeerCandidates([..._peers, ...peers]);
    _peers = core.vaultPeers(candidates, candidates.map(verified).toList());
    return vault.running.vaultFriends(_peers);
  }

  void _show(String text) {
    if (_closed) return;
    if (text.isEmpty) {
      onUpdate?.call(null);
      return;
    }
    final data = DeliveryView.read(jsonDecode(text));
    final first = _first;
    _first = null;
    if (first != null) {
      first.complete(data);
    } else {
      onUpdate?.call(data);
    }
  }

  Future<DeliveryView> request(String peer, String grant) async {
    if (_closed || _first != null || !verified(peer)) denied();
    final first = _first = Completer<DeliveryView>();
    first.future.ignore();
    try {
      await friends([peer]);
      if (_closed || !verified(peer) || !await vault.running.vaultLook(peer, grant)) denied();
      return await first.future;
    } finally {
      if (identical(_first, first)) _first = null;
    }
  }

  Future<bool> deliver(String peer, Json packet) async {
    if (_closed || !verified(peer)) return false;
    try {
      await send(peer, packet);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> receive(String peer, Json packet) async {
    if (_closed || !verified(peer)) return;
    try {
      await friends([peer]);
      if (!_closed && verified(peer)) {
        await vault.running.vaultHeard(peer, jsonEncode(packet));
      }
    } on JsonUnsupportedObjectError {
      // Invalid packets, like unrecognised wire records, are ignored.
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    unawaited(_handed.cancel());
    _first?.completeError(const VaultUnavailable());
    _first = null;
    if (identical(vault.exchange, this)) vault.exchange = null;
  }
}
