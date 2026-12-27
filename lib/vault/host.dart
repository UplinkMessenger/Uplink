// Connects the Vault plugin to the account, friends and network. It stops when the app is locked or signed out.
// Also says which friends are verified by safety number, which Drop and the chats ask too.
import 'dart:async';
import 'package:uplink_core/uplink_core.dart' as core;

import '../app_state.dart';
import '../app_lock/app_lock.dart';
import '../friends/buddies.dart';
import '../friends/safety_number.dart';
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

bool canHostVault(PackPlugin plugin) => core.vaultHost(
  reviewed: plugin.source == PluginSource.reviewed,
  approved: plugin.approval != null,
  paused: plugin.paused,
  feature: plugin.pack.core == CoreFeature.vault,
);

PackPlugin? vaultPlugin(AppState app) {
  if (!core.vaultDevice(PlatformInfo.isWeb, Sms.ownNetwork)) return null;
  final registry = PluginRegistry.instance;
  return registry.plugins
      .whereType<PackPlugin>()
      .where((p) => canHostVault(p) && registry.isOn(p, AppStore(app)))
      .firstOrNull;
}

String? vaultAccount() => core.vaultOwner(Net.instance.id, Buddies.instance.me?.id);

bool verifiedBuddy(AppState app, String id) {
  final friends = Buddies.instance;
  final b = friends.byId(id);
  if (b == null) return false;
  return core.vaultVerified(
    id: id,
    buddy: b.id,
    state: b.state,
    address: friends.byAddress('@${b.username}')?.id,
    key: b.key,
    kept: app.choice(SafetyNumber.keptName, '{}'),
  );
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

  bool get active => core.vaultCurrent(
    mounted: !vault.closed,
    sameTry: true,
    grant: granted(),
    sameAccount: vaultAccount() == vault.account,
    locked: AppLock.instance.locked,
    plugin: vaultPlugin(app) != null,
  );
  bool verified(String id) {
    final live = active;
    return core.vaultPeer(
      active: live,
      verified: live && verifiedBuddy(app, id),
      knownKey: Net.instance.byId(id)?.key != null,
    );
  }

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
    if (!core.vaultPacket(
      kind: r.envelope.kind,
      encrypted: r.sealed,
      peerKey: r.peer.key != null,
    )) {
      return;
    }
    if (!verified(r.peer.id)) return;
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
