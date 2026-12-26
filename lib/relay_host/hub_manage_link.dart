import 'dart:async';

import 'package:meta/meta.dart' show visibleForTesting;
import 'package:uplink_core/uplink_core.dart';

import 'package:uplink_routes/carrier.dart';
import '../net/hub_carrier.dart';
import '../net/net.dart';
import 'manage.dart';
import 'remote_relay.dart';

/// The link that carries Settings › Host Relay's requests to a relay on another device (docs/network/circle-relays.md, section
/// 9). Each request is the device's
/// ([ManageRequest], signed by the app's own key, which the relay's managers.json names once paired), given to the
/// official relay the relay dialled as `{"dir":"relay-manage","relay","m"}`, which passes it over the relay's link
/// (services/relay/lib/manage_link.dart) and gives back its answer ([ManageAnswer], signed by the relay's key, checked here).
/// That official relay is the one its pairing link names ([RelayPairing.viaOf]); the app's own where it is that one or
/// none was named, else a connection of its own to it, made with the app's key as it is first needed.
RelayManageLink? makeManageLink() => HubManageLink();

/// The official relay a relay on another device dials unless told another: the headless relay's own default
/// (UplinkMessenger/relay-app's headless/lib/headless_relay.dart, `HeadlessRelay.defaultVia`).
const relayDefaultVia = 'wss://deepspaceshipping.co/hub';

/// The official relay to ask a relay through, by what was typed to pair with it: the one its link names; where only
/// its name and code were typed, the one relays dial unless told another.
String? pairingVia(String typed) => RelayPairing.viaOf(typed) ?? (RelayPairing.parse(typed) != null ? relayDefaultVia : null);

class HubManageLink implements RelayManageLink {
  HubManageLink({
    HubCarrier? Function()? own,
    NetSigner? Function()? signer,
    this.wait = const Duration(seconds: 20),
    this.connectWait = const Duration(seconds: 10),
    @visibleForTesting HubCarrier Function(String url, NetSigner signer)? makeHub,
  })  : _own = own ?? (() => Net.instance.hub),
        _signer = signer ?? (() => Net.instance.hub?.signer),
        _makeHub = makeHub ?? ((url, signer) => HubCarrier(url: url, signer: signer, core: Net.instance.hub?.core));

  final HubCarrier? Function() _own;
  final NetSigner? Function() _signer;
  final HubCarrier Function(String url, NetSigner signer) _makeHub;
  final Duration wait;
  final Duration connectWait;

  /// Connections of its own to official relays other than the app's, by address, closed after [idle] unused.
  final Map<String, HubCarrier> _others = {};
  final Map<String, int> _active = {};
  final Map<String, Timer> _idle = {};
  static const idle = Duration(minutes: 2);

  /// How many extra relay connections are currently held open, for tests.
  @visibleForTesting
  int get otherCount => _others.length;

  /// Said for a code that isn't a relay's pairing code: the words the screen already has for an empty one.
  static const badCode = RemoteRelays.noCode;

  @override
  Future<({String relay, String label})> pair(String code) async {
    final p = RelayPairing.parse(code);
    if (p == null) throw const RelayManageError(badCode);
    final a = await _ask(p.$1, ManageOp.pair, {'code': p.$2, 'name': 'Uplink'}, pairingVia(code) ?? '');
    if (a.ok) return (relay: p.$1, label: 'Relay ${p.$1.substring(0, 6)}');
    throw RelayManageError(a.err);
  }

  @override
  Future<Map<String, Object?>> manage(String relay, String op, [Map<String, Object?> body = const {}, String via = '']) async {
    final a = await _ask(relay, op, body, via);
    if (a.ok) return a.body;
    // What the screens read as a problem with the limits given, not as the relay out of reach.
    if (op == ManageOp.setLimits) return {'problem': a.err};
    throw RelayManageError(a.err);
  }

  Future<({bool ok, Map<String, Object?> body, String err})> _ask(String relay, String op, Map<String, Object?> body, String via) async {
    final signer = _signer();
    if (signer == null) throw const RelayManageError(RemoteRelay.unreached);
    final acquired = await _hubFor(via, signer);
    final hub = acquired.hub;
    final otherKey = acquired.otherKey;
    if (hub == null) throw const RelayManageError(RemoteRelay.unreached);
    StreamSubscription<Map<String, dynamic>>? sub;
    try {
      final req = await ManageRequest.makeSigned(signer.sign, id: signer.id, publicKey: signer.publicKey, relay: relay, op: op, body: body);
      final n = req['n'] as String;
      final done = Completer<Map<String, dynamic>>();
      sub = hub.handles.listen((m) {
        if (done.isCompleted || m['dir'] != 'relay-manage' || m['relay'] != relay) return;
        final a = m['a'];
        // Its answer to this request, or the official relay saying it can't pass it (not linked there, or no answer).
        if ((a is Map && a['n'] == n) || (a == null && m['ok'] == false)) done.complete(m);
      });
      if (!hub.sayHandles({'dir': 'relay-manage', 'relay': relay, 'm': req})) throw const RelayManageError(RemoteRelay.unreached);
      final m = await done.future.timeout(wait, onTimeout: () => throw const RelayManageError(RemoteRelay.unreached));
      final a = m['a'];
      if (a is! Map) throw const RelayManageError(RemoteRelay.unreached);
      final answer = a.cast<String, Object?>();
      if (ManageAnswer.check(answer, relay: relay, nonce: n) != null) throw const RelayManageError(RemoteRelay.unreached);
      final b = answer['body'];
      return (ok: answer['ok'] == true, body: b is Map ? b.cast<String, Object?>() : <String, Object?>{}, err: answer['err'] is String ? answer['err'] as String : RemoteRelay.unreached);
    } finally {
      await sub?.cancel();
      if (otherKey != null) _releaseOther(otherKey);
    }
  }

  /// The connection to ask through: the app's own where [via] is its relay or none was named; else one of its own.
  Future<({HubCarrier? hub, String? otherKey})> _hubFor(String via, NetSigner signer) async {
    final own = _own();
    final key = relayCanonical(via) ?? via;
    if (via.isEmpty || (own != null && (relayCanonical(own.url) ?? own.url) == key)) {
      return (hub: own, otherKey: null);
    }
    _idle.remove(key)?.cancel();
    final hub = _others[key] ??= _makeHub(via, signer);
    _active[key] = (_active[key] ?? 0) + 1;
    try {
      if (hub.state.value != CarrierState.up) {
        unawaited(hub.start());
        await _waitUp(hub, connectWait);
      }
      if (hub.state.value != CarrierState.up) {
        _dropOther(key, hub);
        return (hub: null, otherKey: null);
      }
      return (hub: hub, otherKey: key);
    } catch (_) {
      _dropOther(key, hub);
      rethrow;
    }
  }

  /// Waits for [hub.state] to reach [CarrierState.up] using its [ValueNotifier] listener instead of polling.
  Future<void> _waitUp(HubCarrier hub, Duration limit) async {
    if (hub.state.value == CarrierState.up) return;
    final up = Completer<void>();
    void check() {
      if (hub.state.value == CarrierState.up && !up.isCompleted) up.complete();
    }

    hub.state.addListener(check);
    try {
      check();
      await up.future.timeout(limit, onTimeout: () {});
    } finally {
      hub.state.removeListener(check);
    }
  }

  void _dropOther(String key, HubCarrier hub) {
    final left = (_active[key] ?? 1) - 1;
    if (left > 0) {
      _active[key] = left;
      return;
    }
    _active.remove(key);
    _idle.remove(key)?.cancel();
    if (identical(_others[key], hub)) _others.remove(key);
    unawaited(hub.dispose());
  }

  void _releaseOther(String key) {
    final left = (_active[key] ?? 1) - 1;
    if (left > 0) {
      _active[key] = left;
      return;
    }
    _active.remove(key);
    if (!_others.containsKey(key)) return;
    _rest(key);
  }

  void _rest(String key) {
    _idle.remove(key)?.cancel();
    _idle[key] = Timer(idle, () {
      _idle.remove(key);
      if ((_active[key] ?? 0) > 0) return;
      final hub = _others.remove(key);
      if (hub != null) unawaited(hub.dispose());
    });
  }

  /// Stops all extra relay connections held by this link and cancels their idle timers.
  Future<void> close() async {
    for (final t in _idle.values) {
      t.cancel();
    }
    _idle.clear();
    _active.clear();
    final hubs = _others.values.toList();
    _others.clear();
    for (final hub in hubs) {
      await hub.dispose();
    }
  }
}
