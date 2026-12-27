// Connects the Vault plugin to the account, friends and network. It stops when the app is locked or signed out.
// Also says which friends are verified by safety number, which Drop and the chats ask too.
import 'dart:async';
import 'package:uplink_core/uplink_core.dart' as core;

import '../app_state.dart';
import '../app_lock/app_lock.dart';
import '../friends/buddies.dart';
import '../friends/safety_number.dart';
import 'package:uplink_crypto/crypto.dart';
import '../net/net.dart';
import 'package:uplink_crypto/packet.dart';
import '../net/switchboard.dart';
import '../platform_info.dart';
import '../plugins/pack/pack.dart';
import '../plugins/plugin.dart';
import '../plugins/registry.dart';
import '../sms.dart';
import 'exchange.dart';
import 'vault.dart';

bool canHostVault(PackPlugin plugin) =>
    plugin.source == PluginSource.reviewed &&
    plugin.approval != null &&
    !plugin.paused &&
    plugin.pack.core == CoreFeature.vault;

PackPlugin? vaultPlugin(AppState app) {
  if (PlatformInfo.isWeb || !Sms.ownNetwork) return null;
  final registry = PluginRegistry.instance;
  return registry.plugins
      .whereType<PackPlugin>()
      .where((p) => canHostVault(p) && registry.isOn(p, AppStore(app)))
      .firstOrNull;
}

String? vaultAccount() {
  final id = Net.instance.id;
  if (!vaultId(id) || Buddies.instance.me?.id != id) return null;
  return id;
}

bool verifiedBuddy(AppState app, String id) {
  final friends = Buddies.instance;
  final b = friends.byId(id);
  if (b == null ||
      b.state != 'yes' ||
      b.id != id ||
      friends.byAddress('@${b.username}')?.id != id) {
    return false;
  }
  final key = SafetyNumber.keyBytes(b.key);
  return key != null &&
      NetCrypto.idOf(key) == id &&
      SafetyNumber.verified(app, id: id, key: b.key);
}

class VaultHost {
  VaultHost(
    this.app,
    this.vault,
    this.granted,
    void Function(DeliveryView?) changed,
    void Function() spent, {
    void Function(String)? onShut,
  }) {
    exchange = VaultExchange(
      vault,
      verified,
      _send,
      onUpdate: changed,
      onShut: onShut,
      onSpent: spent,
    );
    unawaited(exchange.friends(Buddies.instance.friends.map((it) => it.id)));
    Net.instance.listen(_receive);
  }
  final AppState app;
  final Vault vault;
  final bool Function() granted;
  late final VaultExchange exchange;

  bool get active =>
      !vault.closed &&
      !AppLock.instance.locked &&
      vaultAccount() == vault.account &&
      granted() &&
      vaultPlugin(app) != null;
  bool verified(String id) =>
      active && verifiedBuddy(app, id) && Net.instance.byId(id)?.key != null;

  static final _kind = core.vaultKind();
  Future<void> _send(String id, Json data) async {
    final peer = Net.instance.byId(id);
    if (peer == null || !verified(id)) denied();
    await Net.instance.send(
      peer,
      Envelope(kind: _kind, body: data, ack: false),
    );
  }

  void _receive(Received r) {
    if (r.envelope.kind != _kind ||
        !r.sealed ||
        r.peer.key == null ||
        !verified(r.peer.id)) {
      return;
    }
    unawaited(exchange.receive(r.peer.id, r.envelope.body));
  }

  // The screen can be reopened while a final write or file close is pending.
  // Wait only for sessions already closing. DeviceStore still rejects a live owner.
  static final _closing = <String, Future<void>>{};
  static Future<void> waitForClose(String account) async {
    await _closing[account];
  }

  bool _detached = false;

  void close() {
    // A failed write closes the vault independently of its host.
    if (_detached) return;
    _detached = true;
    Net.instance.unlisten(_receive);
    exchange.close();
    _closing[vault.account] = vault.close().whenComplete(() {
      _closing.remove(vault.account);
    });
  }
}
