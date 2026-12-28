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
    _timer = Timer.periodic(Duration(milliseconds: core.dropSweepMillis()), (_) => _clean());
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
  // The shell subscribes to both inboxes even when no transfer is active.
  // Those watches only need the device core. A real wire still attaches the
  // account and relays in _wire, using the very same core.
  late final _core = AppCore.beforeStart(app).running;
  final _watches = <StreamSubscription<List<core.DropItem>>>[];
  final _items = <Parcel>[];
  // Retain the original, revocable grant. Re-enabling a plugin never revives its old deliveries.
  final _grants = <(String, bool), Permit>{};
  void _arrivals(bool pin, List<core.DropItem> items) {
    if (!identical(_live, this)) return;
    // Tokens are local to this update. No text or coordinates make a second
    // trip through the bridge just to match existing callbacks.
    final tokens = <core.DropItem, int>{};
    int? token(core.DropItem? item) =>
        item == null ? null : tokens.putIfAbsent(item, () => tokens.length);
    final grants = [for (final item in items) _grants[(item.peer, pin)]];
    final rows = core.dropMerge(
      location: pin,
      previous: [for (final p in _items) (location: p.location, token: token(p.item))],
      incoming: [
        for (final (i, item) in items.indexed)
          (grants[i]?.call() ?? false) ? token(item) : null,
      ],
    );
    final updated = <Parcel>[];
    for (final row in rows) {
      if (row.previous case final index?) {
        updated.add(_items[index]);
      } else {
        final i = row.incoming!;
        final item = items[i];
        updated.add(Parcel(item.peer, jsonDecode(item.body) as Json, pin, grants[i]!, item: item));
      }
    }
    _items
      ..clear()
      ..addAll(updated);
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
    return () {
      // Reading device can allocate and persist a new ID. Never read it for a
      // grant from a previous account, a locked session or a disposed host.
      final live = identical(_live, this);
      final session = live && core.dropSession(_session, original);
      final valid = core.dropSameHost(
        live: live,
        session: session,
        device: session && device == Account.instance.device,
        address: session && address == Account.instance.address,
      );
      return valid && authorized() && identical(plugin, transferPlugin(app, location: pin));
    };
  }

  bool allowed(String peer, bool pin) => _transport(peer, pin) != null;

  core.DropTransport? _transport(String peer, bool pin) => core.dropTransport(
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
        if (!permit()) return false;
        final route = _transport(peer, pin);
        if (route == null) return false;
        final e = Envelope(kind: route.kind, body: packet, ack: route.ack);
        if (route.hubOnly) {
          return (await Net.instance.sendMine(e, hubOnly: route.hubOnly)).sent;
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
    final reset = core.dropReset(_epoch, AppLock.instance.locked);
    _epoch = reset.epoch;
    if (reset.disarm) armed = null;
    for (final w in _wires.values) {
      w.prune();
    }
    final grants = _grants.entries.toList(growable: false);
    final review = core.dropReview([
      for (final entry in grants)
        (peer: entry.key.$1, location: entry.key.$2, allowed: entry.value()),
    ]);
    for (final i in review.remove) {
      _grants.remove(grants[i].key);
    }
    unawaited(_core.dropClean(
      peers: review.peers,
      pins: review.pins,
      locked: AppLock.instance.locked,
    ));
    final before = _items.length;
    _items.removeWhere((p) => !p.active);
    if (core.dropChanged(locked: AppLock.instance.locked, before: before, after: _items.length)) notifyListeners();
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
