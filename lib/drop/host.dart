// Connects the Drop and Share Location plugins to the account, friends and network, and keeps what has arrived.
// What arrives is kept in memory for 15 minutes and never written down. The exchange itself is lib/drop/wire.dart.
import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';
import 'dart:convert';
import 'package:flutter/widgets.dart';
import '../account/account.dart';
import '../app_lock/app_lock.dart';
import '../app_core.dart';
import '../app_state.dart';
import '../friends/buddies.dart';
import '../friends/friends.dart';
import '../net/net.dart';
import 'package:uplink_crypto/packet.dart';
import '../net/switchboard.dart';
import '../platform_info.dart';
import '../plugins/pack/pack.dart';
import '../plugins/plugin.dart';
import '../plugins/registry.dart';
import '../sms.dart';
import '../vault/host.dart' show verifiedBuddy;
import 'wire.dart';

export '../plugins/pack/pack.dart' show CoreFeature;

PackPlugin? transferPlugin(AppState app, {bool location = false}) {
  if (!core.dropAvailable(PlatformInfo.isWeb, Sms.ownNetwork)) return null;
  final registry = PluginRegistry.instance;
  final plugins = registry.plugins.whereType<PackPlugin>().toList();
  final candidates = core.dropCandidates(
    location,
    [
      for (final p in plugins)
        (
          reviewed: p.source == PluginSource.reviewed,
          approved: p.approval != null,
          paused: p.paused,
          pin: p.pack.core == CoreFeature.sharelocation,
          drop: p.pack.core == CoreFeature.drop,
        ),
    ],
  );
  return candidates.map((i) => plugins[i]).where((p) => registry.isOn(p, AppStore(app))).firstOrNull;
}

class Parcel {
  Parcel(this.peer, this.data, this.location, this.allowed, {this.item});
  final core.DropItem? item;
  final String peer;
  final Json data;
  final bool location;
  final Permit allowed;
  late final int until = item?.until ?? clock() + core.dropLifetime(false);
  bool get active => core.dropCurrent(until: until, now: clock(), arrived: true) && allowed();
  String get from => peer == Net.instance.id
      ? 'My devices'
      : '@${Buddies.instance.byId(peer)?.username}';
}

class Transfers extends ChangeNotifier {
  Transfers._(this.app, this.alert) {
    for (final pin in [true, false]) {
      _watches.add(_core.dropInbox(pin).listen((items) => _arrivals(pin, items)));
    }
    Net.instance.listen(_receive);
    AppLock.instance.addListener(_clean);
    PluginRegistry.instance.addListener(_clean);
    app.addListener(_clean);
    Net.instance.addListener(_clean);
    Account.instance.addListener(_clean);
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _clean());
  }
  static Transfers? _live;
  static Transfers? get live => _live;
  static Transfers bind(AppState app, ValueChanged<String> alert) {
    _live?.dispose();
    return _live = Transfers._(app, alert);
  }

  final AppState app;
  final ValueChanged<String> alert;
  late final Timer _timer;
  late final _core = AppCore.of(app).running;
  final _watches = <StreamSubscription<List<core.DropItem>>>[];
  final _items = <Parcel>[];
  // Retain the original, revocable grant. Re-enabling a plugin never revives its old deliveries.
  final _grants = <(String, bool), Permit>{};
  void _arrivals(bool pin, List<core.DropItem> items) {
    if (!identical(_live, this)) return;
    final old = _items.where((p) => p.location == pin).toList();
    _items.removeWhere((p) => p.location == pin);
    for (final item in items) {
      final permit = _grants[(item.peer, pin)];
      if (permit == null || !permit()) continue;
      final i = old.indexWhere((p) => p.item == item);
      _items.add(i < 0 ? Parcel(item.peer, jsonDecode(item.body) as Json, pin, permit, item: item) : old.removeAt(i));
    }
    notifyListeners();
  }

  Iterable<Parcel> inbox(bool pin) =>
      _items.where((p) => p.location == pin && p.active);
  void forget(Parcel item) {
    _items.remove(item);
    if (item.item case final found?) unawaited(_core.dropForget(item.location, found));
    notifyListeners();
  }

  final _wires = <bool, TransferWire>{};
  Future<String?> Function()? _armed;
  Future<int?>? _token;
  Future<String?> Function()? get armed => _armed;
  set armed(Future<String?> Function()? callback) {
    _armed = callback;
    _token = _core.dropArm(callback != null);
  }
  Future<String?> _clipboard(Permit permit) async {
    final one = _armed, token = _token;
    _armed = null;
    if (one == null || token == null || !permit()) return null;
    final grant = await token;
    if (grant == null) return null;
    Future<bool> check(bool done) => _core.dropArmed(
      token: grant, visible: permit() && identical(token, _token),
      resumed: WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
      done: done,
    );
    if (!await check(false) || !permit() || !identical(token, _token)) return null;
    final value = await one();
    return await check(true) && permit() && identical(token, _token) ? value : null;
  }
  int _epoch = 0;
  int _checking = 0;
  String? get me => Net.instance.id;

  core.DropSession get _session => (
    account: me,
    buddy: Buddies.instance.me?.id,
    epoch: _epoch,
    locked: AppLock.instance.locked,
  );

  Permit? grant(bool pin) {
    final plugin = transferPlugin(app, location: pin);
    if (plugin == null) return null;
    final original = _session;
    if (!core.dropSession(original, null)) return null;
    final authorized = PluginRegistry.instance.authorize(plugin, AppStore(app));
    final device = Account.instance.device;
    final address = Account.instance.address;
    return () =>
        identical(_live, this) &&
        core.dropSession(_session, original) &&
        device == Account.instance.device &&
        address == Account.instance.address &&
        authorized() &&
        identical(plugin, transferPlugin(app, location: pin));
  }

  bool allowed(String peer, bool pin) => core.dropAllowed(
    own: peer == me,
    location: pin,
    signedIn: Account.instance.signedIn,
    verified: peer != me && verifiedBuddy(app, peer),
    hasKey: peer != me && Net.instance.byId(peer)?.key != null,
  );

  TransferWire? _wire(bool pin) {
    final old = _wires[pin];
    if (old != null && old.active) return old;
    old?.close();
    final permit = grant(pin);
    if (permit == null || !permit()) return null;
    return _wires[pin] = TransferWire(
      seat: AppCore.of(app),
      account: me!,
      device: Account.instance.device,
      location: pin,
      permit: permit,
      send: (peer, packet) async {
        if (!permit() || !allowed(peer, pin)) return false;
        final e = Envelope(
          kind: core.dropKind(pin),
          body: packet,
          ack: false,
        );
        if (peer == me) {
          return (await Net.instance.sendMine(
            e,
            hubOnly: true,
            // Require a hub-vouched sender on every account packet.
          )).sent;
        }
        final target = Net.instance.byId(peer);
        if (target == null || target.key == null) return false;
        return (await Net.instance.send(target, e)).sent;
      },
      clipboard: () => _clipboard(permit),
      accept: (peer, data, pulled) {
        if (!permit() || !allowed(peer, pin)) return;
        _grants[(peer, pin)] = () => permit() && allowed(peer, pin);
        unawaited(_core.dropArrived(peer: peer, body: jsonEncode(data), location: pin));
        if (!pulled) {
          alert(
            pin
                ? 'Location received. Tap the pin in your friend chat.'
                : 'Received in Drop. Open Drop in Plugin settings.',
          );
        }
      },
    );
  }

  Future<bool> offer(
    String peer,
    Json? data,
    Permit current, {
    bool pin = false,
  }) async {
    bool ok() => current() && allowed(peer, pin);
    if (!ok()) return false;
    final wire = _wire(pin);
    if (wire == null) return false;
    return wire.offer(peer, data, ok);
  }

  void _receive(Received r) async {
    final peer = r.peer.id, packet = r.envelope.body;
    final device = packet['d'];
    if (device is! String) return;
    final pin = core.dropIncoming(
      kind: r.envelope.kind, sealed: r.sealed, key: r.peer.key != null,
      checking: _checking, device: device,
    );
    if (pin == null || !allowed(peer, pin)) return;
    final wire = _wire(pin);
    if (wire == null) return;
    final hub = r.device;
    final vouch = core.dropVouch(own: peer == me, sender: device, local: wire.device, hub: hub);
    if (vouch == null) return;
    bool current() => wire.active && allowed(peer, pin);
    _checking++;
    try {
      if (vouch && await Friends.instance.vouchOwn(device, hub!) == null) return;
      if (current()) await wire.receive(peer, packet, current);
    } catch (_) {
      // Verification failed or a route disappeared.
    } finally {
      _checking--;
    }
  }

  void _clean() {
    if (AppLock.instance.locked) {
      _epoch++;
      armed = null;
    }
    for (final w in _wires.values) {
      w.prune();
    }
    _grants.removeWhere((key, permit) => !permit());
    unawaited(_core.dropClean(
      peers: [for (final k in _grants.keys) if (!k.$2) k.$1],
      pins: [for (final k in _grants.keys) if (k.$2) k.$1],
      locked: AppLock.instance.locked,
    ));
    final before = _items.length;
    _items.removeWhere((p) => !p.active);
    if (before != _items.length || AppLock.instance.locked) notifyListeners();
  }

  @override
  void dispose() {
    if (!identical(_live, this)) return;
    _live = null;
    _timer.cancel();
    AppLock.instance.removeListener(_clean);
    PluginRegistry.instance.removeListener(_clean);
    app.removeListener(_clean);
    Net.instance.removeListener(_clean);
    Account.instance.removeListener(_clean);
    Net.instance.unlisten(_receive);
    for (final w in _wires.values) {
      w.close();
    }
    for (final watch in _watches) {
      unawaited(watch.cancel());
    }
    _grants.clear();
    unawaited(_core.dropClean(peers: const [], pins: const [], locked: true));
    _items.clear();
    armed = null;
    super.dispose();
  }
}
